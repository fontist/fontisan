# frozen_string_literal: true

module Fontisan
  module Converters
    # Strategy for converting between TTF and OTF outline formats
    #
    # [`OutlineConverter`](lib/fontisan/converters/outline_converter.rb)
    # handles conversion between TrueType (glyf/loca) and CFF outline formats.
    # This involves:
    # - Extracting glyph outlines from source format
    # - Converting to universal [`Outline`](lib/fontisan/models/outline.rb) model
    # - Building target format tables using specialized builders
    # - Updating related tables (maxp, head)
    # - Preserving all other font tables
    # - Optionally preserving rendering hints
    #
    # **Conversion Details:**
    #
    # TTF → OTF:
    # - Extract glyphs from glyf/loca tables
    # - Convert TrueType quadratic curves to universal format
    # - Build complete CFF table with CharStrings INDEX
    # - Remove glyf/loca tables
    # - Update maxp to version 0.5 (CFF format)
    # - Update head table (clear indexToLocFormat)
    #
    # OTF → TTF:
    # - Extract CharStrings from CFF table
    # - Convert CFF cubic curves to universal format
    # - Build glyf and loca tables
    # - Remove CFF table
    # - Update maxp to version 1.0 (TrueType format)
    # - Update head table (set indexToLocFormat)
    #
    # @example Converting TTF to OTF
    #   converter = Fontisan::Converters::OutlineConverter.new
    #   otf_font = converter.convert(ttf_font, target_format: :otf)
    #
    # @example Converting with ConversionOptions
    #   options = ConversionOptions.recommended(from: :ttf, to: :otf)
    #   converter = Fontisan::Converters::OutlineConverter.new
    #   otf_font = converter.convert(ttf_font, options: options)
    #
    # @example Converting with hint preservation
    #   converter = Fontisan::Converters::OutlineConverter.new
    #   otf_font = converter.convert(ttf_font, target_format: :otf, preserve_hints: true)
    class OutlineConverter
      include ConversionStrategy
      include OutlineExtraction
      include CffTableBuilder
      include GlyfTableBuilder
      include OutlineOptimizer

      # Policy when an outline conversion cannot represent source hints.
      option :hint_loss, type: :string, default: "warn",
                         values: %w[error warn ignore],
                         cli: "--hint-loss=POLICY",
                         desc: "Hint loss policy for outline conversion: error, warn, or ignore"

      # Supported outline formats
      SUPPORTED_FORMATS = %i[ttf otf cff2].freeze

      # @return [TrueTypeFont, OpenTypeFont] Source font
      attr_reader :font

      # Initialize converter
      def initialize
        @font = nil
      end

      # Convert font between TTF and OTF formats
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      # @param options [Hash] Conversion options
      # @option options [Symbol] :target_format Target format (:ttf or :otf)
      # @option options [Boolean] :optimize_cff Enable CFF subroutine optimization (default: false)
      # @option options [Boolean] :preserve_hints Preserve rendering hints (default: false)
      # @option options [Boolean] :preserve_variations Keep variation data during conversion (default: true)
      # @option options [Boolean] :generate_instance Generate static instance instead of variable font (default: false)
      # @option options [Hash] :instance_coordinates Axis coordinates for instance generation (default: {})
      # @option options [ConversionOptions] :options ConversionOptions object
      # @return [Hash<String, String>] Map of table tags to binary data
      def convert(font, options = {})
        @font = font
        @options = options

        # Extract ConversionOptions if provided
        conv_options = extract_conversion_options(options)

        @optimize_cff = options.fetch(:optimize_cff, false)
        @preserve_hints = options.fetch(:preserve_hints,
                                        conv_options&.generating_option?(
                                          :hinting_mode, "preserve"
                                        ) || false)
        @preserve_variations = resolve_preserve_variations(options)
        @generate_instance = options.fetch(:generate_instance, false)
        @instance_coordinates = options.fetch(:instance_coordinates, {})
        @hint_loss = options.fetch(
          :hint_loss,
          conv_options&.generating&.fetch(:hint_loss, nil) || "warn",
        ).to_s

        target_format = options[:target_format] || conv_options&.to ||
          detect_target_format(font)
        validate(font, target_format)

        # Apply opening options to source font
        apply_opening_options(font, conv_options) if conv_options

        source_format = detect_format(font)

        # Check if we should generate a static instance instead
        if @generate_instance && variable_font?(font)
          return generate_static_instance(font, source_format, target_format)
        end

        apply_hint_loss_policy(font, source_format, target_format)

        case [source_format, target_format]
        when %i[ttf otf]
          convert_ttf_to_otf(font, options)
        when %i[otf ttf]
          convert_otf_to_ttf(font)
        when %i[cff2 ttf]
          convert_cff2_to_ttf(font)
        when %i[ttf cff2]
          convert_ttf_to_cff2(font)
        else
          raise Fontisan::Error,
                "Unsupported conversion: #{source_format} → #{target_format}"
        end
      end

      # Convert TrueType font to OpenType/CFF
      #
      # Variable sources keep their variation: the output carries a CFF2
      # table with blend deltas and a shared variation store (the CFF1
      # format cannot represent variation). With variation preservation
      # disabled, a static default-outline CFF1 font is produced.
      #
      # @param font [TrueTypeFont] Source font
      # @param options [Hash] Conversion options (currently unused)
      # @return [Hash<String, String>] Target tables
      def convert_ttf_to_otf(font, _options = {})
        if variable_font?(font)
          return convert_ttf_to_cff2(font) if @preserve_variations

          tables = convert_static_ttf_to_otf(font)
          strip_variation_tables!(tables)
          return tables
        end

        convert_static_ttf_to_otf(font)
      end

      # Convert a variable or static TrueType font to a CFF2 table.
      #
      # @param font [TrueTypeFont] Source font
      # @return [Hash<String, String>] Target tables
      def convert_ttf_to_cff2(font)
        Variation::Conversion::TtfToCff2.new(
          font.table_data,
          preserve_variation: @preserve_variations,
        ).convert
      end

      # Convert a CFF2 font to TrueType (glyf + gvar when variable).
      #
      # @param font [OpenTypeFont] Source font
      # @return [Hash<String, String>] Target tables
      def convert_cff2_to_ttf(font)
        Variation::Conversion::Cff2ToTtf.new(
          font.table_data,
          preserve_variation: @preserve_variations,
        ).convert
      end

      # Convert a static TrueType font to OpenType/CFF1.
      #
      # @param font [TrueTypeFont] Source font
      # @return [Hash<String, String>] Target tables
      def convert_static_ttf_to_otf(font)
        # Extract all glyphs from glyf table
        outlines = extract_ttf_outlines(font)

        # Extract hints if preservation is enabled
        hints_per_glyph = @preserve_hints ? extract_ttf_hints(font) : {}

        # Build CharStrings from outlines
        charstrings = outlines.map do |outline|
          builder = Tables::Cff::CharStringBuilder.new
          if outline.empty?
            builder.build_empty
          else
            builder.build(outline)
          end
        end

        # Apply subroutine optimization if enabled
        local_subrs = []
        if @optimize_cff
          begin
            charstrings, local_subrs = optimize_charstrings(charstrings)
          rescue StandardError => e
            # If optimization fails, fall back to unoptimized CharStrings
            warn "CFF optimization failed: #{e.message}, using unoptimized CharStrings"
            local_subrs = []
          end
        end

        # Build CFF table from charstrings and local subrs
        cff_data = build_cff_table(charstrings, local_subrs, font)

        # Copy all tables except glyf/loca
        tables = copy_tables(font, %w[glyf loca])

        # Add CFF table
        tables["CFF "] = cff_data

        # Update maxp table for CFF
        tables["maxp"] = update_maxp_for_cff(font, outlines.length)

        # Update head table for CFF
        tables["head"] = update_head_for_cff(font)

        # Convert and apply hints if preservation is enabled
        if @preserve_hints && hints_per_glyph.any?
          # Extract font-level hints separately
          hint_set = extract_ttf_hint_set(font)

          unless hint_set.empty?
            # Convert TrueType hints to PostScript format
            converter = Hints::HintConverter.new
            ps_hint_set = converter.convert_hint_set(hint_set, :postscript)

            # Apply PostScript hints (validation mode - CFF modification pending)
            applier = Hints::PostScriptHintApplier.new
            tables = applier.apply(ps_hint_set, tables)
          end
        end

        tables
      end

      # Convert OpenType/CFF font to TrueType
      #
      # @param font [OpenTypeFont] Source font
      # @return [Hash<String, String>] Target tables
      def convert_otf_to_ttf(font)
        return convert_cff2_to_ttf(font) if font.has_table?("CFF2")

        # Extract all glyphs from CFF table
        outlines = extract_cff_outlines(font)

        # Extract hints if preservation is enabled
        hints_per_glyph = @preserve_hints ? extract_cff_hints(font) : {}

        # Build glyf and loca tables
        glyf_data, loca_data, loca_format = build_glyf_loca_tables(outlines)

        # Copy all tables except CFF
        tables = copy_tables(font, ["CFF ", "CFF2"])

        # Add glyf and loca tables
        tables["glyf"] = glyf_data
        tables["loca"] = loca_data

        # Update maxp table for TrueType
        tables["maxp"] = update_maxp_for_truetype(font, outlines, loca_format)

        # Update head table for TrueType
        tables["head"] = update_head_for_truetype(font, loca_format)

        # Convert and apply hints if preservation is enabled
        if @preserve_hints && hints_per_glyph.any?
          # Extract font-level hints separately
          hint_set = extract_cff_hint_set(font)

          unless hint_set.empty?
            # Convert PostScript hints to TrueType format
            converter = Hints::HintConverter.new
            tt_hint_set = converter.convert_hint_set(hint_set, :truetype)

            # Apply TrueType hints (writes fpgm/prep/cvt tables)
            applier = Hints::TrueTypeHintApplier.new
            tables = applier.apply(tt_hint_set, tables)
          end
        end

        tables
      end

      # Convert TrueType font to OpenType/CFF
      #
      # @return [Hash<String, String>] Target tables
      def ttf_to_otf
        raise Fontisan::Error, "No font loaded" unless @font

        convert_ttf_to_otf(@font)
      end

      # Convert OpenType/CFF font to TrueType
      #
      # @return [Hash<String, String>] Target tables
      def otf_to_ttf
        raise Fontisan::Error, "No font loaded" unless @font

        convert_otf_to_ttf(@font)
      end

      # Get supported conversions
      #
      # @return [Array<Array<Symbol>>] Supported conversion pairs
      def supported_conversions
        [
          %i[ttf otf],
          %i[otf ttf],
          %i[cff2 ttf],
          %i[ttf cff2],
        ]
      end

      # Validate font for conversion
      #
      # @param font [TrueTypeFont, OpenTypeFont] Font to validate
      # @param target_format [Symbol] Target format
      # @return [Boolean] True if valid
      # @raise [ArgumentError] If font is invalid
      # @raise [Error] If conversion is not supported
      def validate(font, target_format)
        raise ArgumentError, "Font cannot be nil" if font.nil?

        unless font.is_a?(SfntSource)
          raise ArgumentError, "Font must be an SfntSource instance"
        end

        source_format = detect_format(font)
        unless supports?(source_format, target_format)
          raise Fontisan::Error,
                "Conversion #{source_format} → #{target_format} not supported"
        end

        # Check that source font has required tables
        validate_source_tables(font, source_format)

        true
      end

      # Copy non-outline tables from source to target
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      # @param exclude_tags [Array<String>] Tags to exclude
      # @return [Hash<String, String>] Copied tables
      def copy_tables(font, exclude_tags = [])
        tables = {}

        font.table_data.each do |tag, data|
          next if exclude_tags.include?(tag)

          tables[tag] = data if data
        end

        tables
      end

      # Update maxp table for CFF format
      #
      # @param font [TrueTypeFont] Source font
      # @param num_glyphs [Integer] Number of glyphs
      # @return [String] Updated maxp table binary data
      def update_maxp_for_cff(_font, num_glyphs)
        # CFF uses maxp version 0.5 (0x00005000)
        # Structure: version (4 bytes) + numGlyphs (2 bytes)
        [Tables::Maxp::VERSION_0_5, num_glyphs].pack("Nn")
      end

      # Update maxp table for TrueType format
      #
      # @param font [OpenTypeFont] Source font
      # @param outlines [Array<Outline>] Glyph outlines
      # @param loca_format [Integer] Loca format (0 or 1)
      # @return [String] Updated maxp table binary data
      def update_maxp_for_truetype(font, outlines, _loca_format)
        # Get source maxp
        font.table("maxp")
        num_glyphs = outlines.length

        # Calculate statistics from outlines
        max_points = 0
        max_contours = 0

        outlines.each do |outline|
          next if outline.empty?

          contours = outline.to_truetype_contours
          max_contours = [max_contours, contours.length].max

          contours.each do |contour|
            max_points = [max_points, contour.length].max
          end
        end

        # Build maxp v1.0 table
        # We'll use conservative defaults for instruction-related fields
        [
          Tables::Maxp::VERSION_1_0, # version
          num_glyphs,                  # numGlyphs
          max_points,                  # maxPoints
          max_contours,                # maxContours
          0,                           # maxCompositePoints
          0,                           # maxCompositeContours
          2,                           # maxZones
          0,                           # maxTwilightPoints
          0,                           # maxStorage
          0,                           # maxFunctionDefs
          0,                           # maxInstructionDefs
          0,                           # maxStackElements
          0,                           # maxSizeOfInstructions
          0,                           # maxComponentElements
          0,                           # maxComponentDepth
        ].pack("Nnnnnnnnnnnnnnn")
      end

      # Update head table for CFF format
      #
      # @param font [TrueTypeFont] Source font
      # @return [String] Updated head table binary data
      def update_head_for_cff(font)
        font.table("head")
        head_data = font.table_data["head"].dup

        # For CFF fonts, indexToLocFormat is not relevant
        # but we'll set it to 0 for consistency
        # indexToLocFormat is at offset 50 (2 bytes)
        head_data[50, 2] = [0].pack("n")

        head_data
      end

      # Update head table for TrueType format
      #
      # @param font [OpenTypeFont] Source font
      # @param loca_format [Integer] Loca format (0=short, 1=long)
      # @return [String] Updated head table binary data
      def update_head_for_truetype(font, loca_format)
        font.table("head")
        head_data = font.table_data["head"].dup

        # Set indexToLocFormat at offset 50 (2 bytes)
        head_data[50, 2] = [loca_format].pack("n")

        head_data
      end

      # Generate static instance from variable font
      #
      # @param font [TrueTypeFont, OpenTypeFont] Variable font
      # @param source_format [Symbol] Source format
      # @param target_format [Symbol] Target format
      # @return [Hash<String, String>] Static font tables
      def generate_static_instance(font, source_format, target_format)
        # Generate instance at specified coordinates
        fvar = font.table("fvar")
        fvar ? fvar.axes : []

        generator = Variation::InstanceGenerator.new(font,
                                                     @instance_coordinates)
        instance_tables = generator.generate

        # If target format differs from source, convert outlines
        if source_format == target_format
          instance_tables
        else
          # Create temporary font with instance tables
          temp_font = font.class.new
          temp_font.table_data = instance_tables

          # Convert outline format
          case [source_format, target_format]
          when %i[ttf otf]
            convert_ttf_to_otf(temp_font, @options)
          when %i[otf ttf], %i[cff2 ttf]
            convert_otf_to_ttf(temp_font)
          else
            instance_tables
          end
        end
      end

      # Convert variation data during outline conversion
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      # @param target_format [Symbol] Target format
      # @return [Hash, nil] Converted variation data or nil
      def convert_variations(font, target_format)
        return nil unless @preserve_variations
        return nil unless variable_font?(font)

        fvar = font.table("fvar")
        return nil unless fvar

        axes = fvar.axes
        converter = Variation::Converter.new(font, axes)

        # Get glyph count
        maxp = font.table("maxp")
        return nil unless maxp

        glyph_count = maxp.num_glyphs

        # Convert variation data for each glyph
        variation_data = {}
        glyph_count.times do |glyph_id|
          source_format = detect_format(font)

          data = case [source_format, target_format]
                 when %i[ttf otf], %i[ttf cff2]
                   # gvar → blend
                   converter.gvar_to_blend(glyph_id)
                 when %i[otf ttf], %i[cff2 ttf]
                   # blend → gvar
                   converter.blend_to_gvar(glyph_id)
                 end

          variation_data[glyph_id] = data if data
        end

        variation_data.empty? ? nil : variation_data
      end

      # Detect font format from tables
      #
      # @param font [TrueTypeFont, OpenTypeFont] Font to detect
      # @return [Symbol] Format (:ttf, :otf, or :cff2)
      # @raise [Error] If format cannot be detected
      def detect_format(font)
        # Check for CFF2 table first (OpenType variable fonts with CFF2 outlines)
        if font.has_table?("CFF2")
          :cff2
        # Check for CFF table (OpenType/CFF)
        elsif font.has_table?("CFF ")
          :otf
        # Check for glyf table (TrueType)
        elsif font.has_table?("glyf")
          :ttf
        else
          raise Fontisan::Error,
                "Cannot detect font format: missing outline tables (CFF2, CFF, or glyf)"
        end
      end

      # Detect target format as opposite of source
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      # @return [Symbol] Target format
      def detect_target_format(font)
        source = detect_format(font)
        case source
        when :ttf
          :otf
        when :cff2
          :ttf
        else
          :ttf
        end
      end

      # Validate source font has required tables
      #
      # @param font [TrueTypeFont, OpenTypeFont] Font to validate
      # @param format [Symbol] Font format
      # @raise [Error] If required tables are missing
      def validate_source_tables(font, format)
        case format
        when :ttf
          unless font.has_table?("glyf") && font.has_table?("loca")
            raise Fontisan::MissingTableError,
                  "TrueType font missing required glyf or loca table"
          end
          # Also verify tables can actually be loaded
          unless font.table("glyf") && font.table("loca")
            raise Fontisan::MissingTableError,
                  "TrueType font missing required glyf or loca table"
          end
        when :cff2
          unless font.has_table?("CFF2")
            raise Fontisan::MissingTableError,
                  "CFF2 font missing required CFF2 table"
          end
          unless font.table("CFF2")
            raise Fontisan::MissingTableError,
                  "CFF2 font missing required CFF2 table"
          end
        when :otf
          unless font.has_table?("CFF ") || font.has_table?("CFF2")
            raise Fontisan::MissingTableError,
                  "OpenType font missing required CFF or CFF2 table"
          end
          # Verify at least one can be loaded
          unless font.table("CFF ") || font.table("CFF2")
            raise Fontisan::MissingTableError,
                  "OpenType font missing required CFF or CFF2 table"
          end
        end

        # Common required tables
        %w[head hhea maxp].each do |tag|
          unless font.has_table?(tag)
            raise Fontisan::MissingTableError,
                  "Font missing required #{tag} table"
          end
          # Verify table can actually be loaded
          unless font.table(tag)
            raise Fontisan::MissingTableError,
                  "Font missing required #{tag} table"
          end
        end
      end

      # Enforce the explicit hint-loss policy for cross-outline conversion.
      #
      # TrueType bytecode (fpgm/prep/glyph instructions + CVT) and CFF
      # hintmask/cntrmask + Private DICT hint parameters cannot be represented
      # in the other outline format; conversion may approximate them at best.
      #
      # @param font [SfntSource]
      # @param source_format [Symbol]
      # @param target_format [Symbol]
      # @raise [Fontisan::HintLossError] when policy is "error" and hints exist
      def apply_hint_loss_policy(font, source_format, target_format)
        return if source_format == target_format
        return unless source_has_hints?(font, source_format)
        return if @hint_loss == "ignore"

        message =
          "conversion #{source_format.to_s.upcase} -> " \
          "#{target_format.to_s.upcase} cannot represent source hinting " \
          "exactly; hinting information may be lost or approximated"
        if @hint_loss == "error"
          raise Fontisan::HintLossError, message
        end

        Kernel.warn("Warning: #{message}")
      end
      private :apply_hint_loss_policy

      def source_has_hints?(font, source_format)
        case source_format
        when :ttf then truetype_hints_present?(font)
        when :otf, :cff2 then cff_hints_present?(font, source_format)
        else false
        end
      rescue StandardError
        false
      end
      private :source_has_hints?

      def truetype_hints_present?(font)
        return true if %w[fpgm prep cvt\ ].any? do |tag|
          raw = font.table_data(tag)
          raw && !raw.empty?
        end

        maxp = font.table("maxp")
        glyf = font.table("glyf")
        loca = font.table("loca")
        head = font.table("head")
        return false unless maxp && glyf && loca && head

        loca.parse_with_context(head.index_to_loc_format, maxp.num_glyphs)
        maxp.num_glyphs.times do |gid|
          glyph = glyf.glyph_for(gid, loca, head)
          next unless glyph.is_a?(Fontisan::Tables::SimpleGlyph) ||
            glyph.is_a?(Fontisan::Tables::CompoundGlyph)

          return true if glyph.instructions && !glyph.instructions.empty?
        end
        false
      end
      private :truetype_hints_present?

      def cff_hints_present?(font, source_format)
        tag = source_format == :cff2 ? "CFF2" : "CFF "
        raw = font.table_data(tag)
        return false if raw.nil? || raw.empty?

        if source_format == :cff2
          cff = font.table("CFF2")
          return false unless cff

          return true if cff_private_hints?(cff.private_dict(0))

          index = cff.charstrings_index(0)
          return true if index&.to_a&.any? { |cs| type2_hints?(cs) }

          gsubrs = cff.global_subrs
          return true if gsubrs&.to_a&.any? { |cs| type2_hints?(cs) }

          return false
        end

        cff = font.table("CFF ")
        return false unless cff

        return true if cff_private_hints?(cff.private_dict(0))

        index = cff.charstrings_index(0)
        if index&.to_a&.any? { |cs| type2_hints?(cs) }
          return true
        end

        gsubrs = cff.global_subr_index
        gsubrs&.to_a&.any? { |cs| type2_hints?(cs) }
      rescue StandardError
        false
      end
      private :cff_hints_present?

      def cff_private_hints?(priv)
        return false unless priv.is_a?(Fontisan::Tables::Cff::PrivateDict)

        hash = priv.raw_hash
        keys = %i[blue_values other_blues family_blues family_other_blues
                  std_hw std_vw stem_snap_h stem_snap_v blue_scale blue_shift
                  blue_fuzz]
        keys.any? do |key|
          val = hash[key]
          !val.nil? && (val.is_a?(Array) || val.is_a?(String) ? !val.empty? : true)
        end
      end
      private :cff_private_hints?

      # Lightweight Type 2 scan for hint operators (skips operand bytes).
      def type2_hints?(bytes)
        return false if bytes.nil? || bytes.empty?

        data = bytes.b
        i = 0
        len = data.bytesize
        while i < len
          b = data.getbyte(i)
          if b == 28
            i += 3
          elsif b == 255
            i += 5
          elsif b >= 32
            i += 1
            if b >= 247 && b <= 254
              i += 1
            end
          else
            return true if [1, 3, 18, 19, 20, 23].include?(b)

            i += if b == 12
                   2
                 else
                   1
                 end
          end
        end
        false
      end
      private :type2_hints?

      # Extract hints from TrueType font
      #
      # @param font [TrueTypeFont] Source font
      # @return [Hash<Integer, Array<Hint>>] Map of glyph ID to hints
      def extract_ttf_hints(font)
        hints_per_glyph = {}
        extractor = Hints::TrueTypeHintExtractor.new

        # Get required tables
        head = font.table("head")
        maxp = font.table("maxp")
        loca = font.table("loca")
        glyf = font.table("glyf")

        # Parse loca with context
        loca.parse_with_context(head.index_to_loc_format, maxp.num_glyphs)

        # Extract hints from each glyph
        maxp.num_glyphs.times do |glyph_id|
          glyph = glyf.glyph_for(glyph_id, loca, head)
          next if glyph.nil? || glyph.empty?

          hints = extractor.extract(glyph)
          hints_per_glyph[glyph_id] = hints if hints.any?
        end

        hints_per_glyph
      rescue StandardError => e
        warn "Failed to extract TrueType hints: #{e.message}"
        {}
      end

      # Extract hints from CFF font
      #
      # @param font [OpenTypeFont] Source font
      # @return [Hash<Integer, Array<Hint>>] Map of glyph ID to hints
      def extract_cff_hints(font)
        hints_per_glyph = {}
        extractor = Hints::PostScriptHintExtractor.new

        # Get CFF table
        cff = font.table("CFF ")
        return {} unless cff

        # Get number of glyphs
        num_glyphs = cff.glyph_count

        # Extract hints from each CharString
        num_glyphs.times do |glyph_id|
          charstring = cff.charstring_for_glyph(glyph_id)
          next if charstring.nil?

          hints = extractor.extract(charstring)
          hints_per_glyph[glyph_id] = hints if hints.any?
        end

        hints_per_glyph
      rescue StandardError => e
        warn "Failed to extract CFF hints: #{e.message}"
        {}
      end

      # Extract complete TrueType hint set from font
      #
      # @param font [TrueTypeFont] Source font
      # @return [HintSet] Complete hint set
      def extract_ttf_hint_set(font)
        extractor = Hints::TrueTypeHintExtractor.new
        extractor.extract_from_font(font)
      rescue StandardError => e
        warn "Failed to extract TrueType hint set: #{e.message}"
        Models::HintSet.new(format: :truetype)
      end

      # Extract complete PostScript hint set from font
      #
      # @param font [OpenTypeFont] Source font
      # @return [HintSet] Complete hint set
      def extract_cff_hint_set(font)
        extractor = Hints::PostScriptHintExtractor.new
        extractor.extract_from_font(font)
      rescue StandardError => e
        warn "Failed to extract PostScript hint set: #{e.message}"
        Models::HintSet.new(format: :postscript)
      end

      # Resolve the variation-preservation option. Both the singular
      # (:preserve_variation) and legacy plural (:preserve_variations) keys
      # are accepted; nil means the auto default (true).
      #
      # @param options [Hash]
      # @return [Boolean]
      def resolve_preserve_variations(options)
        value = if options.key?(:preserve_variation)
                  options[:preserve_variation]
                else
                  options.fetch(:preserve_variations, true)
                end
        value.nil? || value
      end

      # Remove variation tables from a static conversion output.
      #
      # @param tables [Hash<String, String>]
      # @return [Hash<String, String>]
      def strip_variation_tables!(tables)
        %w[fvar avar STAT gvar cvar HVAR VVAR MVAR].each do |tag|
          tables.delete(tag)
        end
        tables
      end

      # Check if font is a variable font
      #
      # @param font [TrueTypeFont, OpenTypeFont] Font to check
      # @return [Boolean] True if font has variation tables
      def variable_font?(font)
        font.has_table?("fvar")
      end

      # Extract ConversionOptions from options hash
      #
      # @param options [Hash, ConversionOptions] Options or hash containing :options key
      # @return [ConversionOptions, nil] Extracted ConversionOptions or nil
      def extract_conversion_options(options)
        return options if options.is_a?(ConversionOptions)

        options[:options] if options.is_a?(Hash)
      end

      # Apply opening options to source font
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      # @param conv_options [ConversionOptions] Conversion options with opening options
      def apply_opening_options(font, conv_options)
        return unless conv_options

        # Decompose composites if requested
        if conv_options.opening_option?(:decompose_composites)
          decompose_composite_glyphs(font)
        end

        # Interpret OpenType tables if requested
        if conv_options.opening_option?(:interpret_ot)
          # Ensure GSUB/GPOS tables are fully loaded
          interpret_opentype_features(font)
        end

        # Note: scale_to_1000 and convert_curves are handled during conversion
        # These options affect the conversion process itself
      end

      # Decompose composite glyphs in font
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      def decompose_composite_glyphs(_font)
        # Placeholder: Decompose composite glyphs
        # A full implementation would:
        # 1. Identify composite glyphs (TrueType: flags & 0x0020, CFF: seac operator)
        # 2. Extract component outlines
        # 3. Merge into single glyph
        #
        # For now, this is a no-op placeholder
        nil
      end

      # Interpret OpenType layout features
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      def interpret_opentype_features(_font)
        # Placeholder: Interpret GSUB/GPOS tables
        # A full implementation would:
        # 1. Parse GSUB table for substitution rules
        # 2. Parse GPOS table for positioning rules
        # 3. Store interpreted features for later use
        #
        # For now, this is a no-op placeholder
        nil
      end
    end
  end
end
