# frozen_string_literal: true

require "yaml"

module Fontisan
  module Converters
    # Main orchestrator for font format conversions
    #
    # [`FormatConverter`](lib/fontisan/converters/format_converter.rb) is the
    # primary entry point for all format conversion operations. It:
    # - Selects appropriate conversion strategy based on source/target formats
    # - Validates conversions against the conversion matrix
    # - Validates user-supplied options against the selected strategy's schema
    # - Delegates actual conversion to strategy implementations
    # - Provides clean error messages for unsupported conversions
    #
    # The converter uses a strategy pattern with pluggable strategies for
    # different conversion types. Each strategy declares its own options via
    # the `ConversionStrategy.option` DSL; the converter enforces the
    # format ↔ option mapping at runtime.
    #
    # @example Converting TTF to OTF
    #   converter = Fontisan::Converters::FormatConverter.new
    #   tables = converter.convert(font, :otf)
    #   FontWriter.write_to_file(tables, 'output.otf',
    #                            sfnt_version: 0x4F54544F)
    #
    # @example Same-format copy
    #   converter = Fontisan::Converters::FormatConverter.new
    #   tables = converter.convert(font, :ttf)  # TTF to TTF
    #   FontWriter.write_to_file(tables, 'copy.ttf')
    class FormatConverter
      # Registry of all strategy classes. Single source of truth for option
      # discovery and strategy lookup. Add a new format by appending its
      # strategy class here.
      STRATEGY_CLASSES = [
        TableCopier,
        OutlineConverter,
        Type1Converter,
        WoffWriter,
        Woff2Encoder,
        SvgGenerator,
      ].freeze

      class << self
        # All option names declared by any strategy. Used by ConversionOptions
        # to keep its generating-options list in sync without duplicating the
        # schema.
        #
        # @return [Array<Symbol>]
        def all_strategy_option_names
          STRATEGY_CLASSES.flat_map { |k| k.supported_options.map(&:name) }.uniq
        end

        # Look up the strategy class that handles a given conversion.
        #
        # @param source_format [Symbol]
        # @param target_format [Symbol]
        # @return [Class, nil]
        def strategy_class_for(source_format, target_format)
          STRATEGY_CLASSES.find do |klass|
            klass.new.supports?(source_format, target_format)
          rescue NotImplementedError
            false
          end
        end

        # Strategies whose supported_conversions include the given target.
        #
        # @param target_format [Symbol]
        # @return [Array[Class]]
        def strategies_for_target(target_format)
          STRATEGY_CLASSES.select do |klass|
            klass.new.supported_conversions.any? { |(_, t)| t == target_format }
          rescue NotImplementedError
            false
          end
        end

        # Cross-format option check, independent of source format. Used by
        # OutputWriter (which doesn't know the source format at write time)
        # to catch e.g. `--brotli-quality` passed with `--to woff`.
        #
        # @param target_format [Symbol]
        # @param options [Hash]
        # @return [void]
        # @raise [ArgumentError] if a user-supplied option is declared only by
        #   strategies that don't handle this target
        def validate_options_for_target!(target_format, options)
          handlers = strategies_for_target(target_format)
          handler_names = handlers.flat_map do |k|
            k.supported_options.map(&:name)
          end.to_set
          non_handler_names = (STRATEGY_CLASSES - handlers)
            .flat_map { |k| k.supported_options.map(&:name) }

          conflicts = options.keys.select do |k|
            non_handler_names.include?(k.to_sym)
          end
          return if conflicts.empty?

          accepted = handler_names.empty? ? "(none)" : handler_names.join(", ")
          raise ArgumentError,
                "Option(s) #{conflicts.map(&:inspect).join(', ')} do not apply " \
                "to --to #{target_format}. Accepted for #{target_format}: #{accepted}"
        end
      end
      # @return [Hash] Conversion matrix loaded from config
      attr_reader :conversion_matrix

      # @return [Array] Available conversion strategies
      attr_reader :strategies

      # Initialize converter with strategies
      #
      # @param conversion_matrix_path [String, nil] Path to conversion matrix
      #   config. If nil, uses default.
      def initialize(conversion_matrix_path: nil)
        @strategies = self.class::STRATEGY_CLASSES.map(&:new)
        load_conversion_matrix(conversion_matrix_path)
      end

      # Convert font to target format
      #
      # This is the main entry point for format conversion. It:
      # 1. Detects source format from font
      # 2. Validates conversion is supported
      # 3. Selects appropriate strategy
      # 4. Delegates conversion to strategy
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      # @param target_format [Symbol] Target format (:ttf, :otf, :woff2, :svg)
      # @param options [Hash] Additional conversion options
      # @option options [Boolean] :preserve_variation Preserve variation data
      #   (default: true)
      # @option options [Boolean] :preserve_hints Preserve rendering hints
      #   (default: false)
      # @option options [Hash] :instance_coordinates Coordinates for variable→SVG
      # @option options [Integer] :instance_index Named instance index for variable→SVG
      # @return [Hash<String, String>] Map of table tags to binary data
      # @raise [ArgumentError] If parameters are invalid
      # @raise [Error] If conversion is not supported
      #
      # @example
      #   tables = converter.convert(font, :otf)
      #
      # @example Variable font to SVG at specific weight
      #   result = converter.convert(variable_font, :svg, instance_coordinates: { "wght" => 700.0 })
      #
      # @example Convert with hint preservation
      #   tables = converter.convert(font, :otf, preserve_hints: true)
      def convert(font, target_format, options = {})
        validate_parameters!(font, target_format)

        source_format = detect_format(font)
        validate_conversion_supported!(source_format, target_format)

        # Special case: Variable font to SVG
        if variable_font?(font) && target_format == :svg
          return convert_variable_to_svg(font, options)
        end

        strategy = select_strategy(source_format, target_format)

        # Enforce format ↔ option mapping at the orchestrator level so each
        # strategy only sees options it declared. Cross-format misuse
        # (e.g., `--zlib-level` on a WOFF2 conversion) raises here with a
        # clear message; the strategy itself never has to defensively
        # ignore unknown keys.
        validate_strategy_options!(strategy, source_format, target_format,
                                   options)
        sliced = slice_strategy_options(options, strategy)
        preserve_variation = preserve_variation_option(options)
        if strategy.is_a?(OutlineConverter)
          sliced = sliced.merge(preserve_variation: preserve_variation)
        end

        tables = strategy.convert(
          font,
          sliced.merge(target_format: target_format),
        )

        # Preserve variation data if requested and font is variable
        if preserve_variation && variable_font?(font)
          tables = preserve_variation_data(
            font,
            tables,
            source_format,
            target_format,
            options,
          )
        end

        tables
      end

      # Check if a conversion is supported
      #
      # @param source_format [Symbol] Source format
      # @param target_format [Symbol] Target format
      # @return [Boolean] True if conversion is supported
      def supported?(source_format, target_format)
        return false unless conversion_matrix

        conversions = conversion_matrix["conversions"]
        return false unless conversions

        conversions.any? do |conv|
          conv["from"] == source_format.to_s &&
            conv["to"] == target_format.to_s
        end
      end

      # Get list of supported target formats for a source format
      #
      # @param source_format [Symbol] Source format
      # @return [Array<Symbol>] Supported target formats
      def supported_targets(source_format)
        return [] unless conversion_matrix

        conversions = conversion_matrix["conversions"]
        return [] unless conversions

        conversions
          .select { |conv| conv["from"] == source_format.to_s }
          .map { |conv| conv["to"].to_sym }
      end

      # Get all supported conversions
      #
      # @return [Array<Hash>] Array of conversion hashes with :from and :to
      def all_conversions
        return [] unless conversion_matrix

        conversions = conversion_matrix["conversions"]
        return [] unless conversions

        conversions.map do |conv|
          { from: conv["from"].to_sym, to: conv["to"].to_sym }
        end
      end

      # Methods below were private; made public for testability (TODO 30)

      # Convert variable font to SVG at specific coordinates
      #
      # @param font [TrueTypeFont, OpenTypeFont] Variable font
      # @param options [Hash] Conversion options
      # @option options [Hash] :instance_coordinates Design space coordinates
      # @option options [Integer] :instance_index Named instance index
      # @return [Hash] Hash with :svg_xml key
      def convert_variable_to_svg(font, options = {})
        coordinates = options[:instance_coordinates] || {}
        generator = Variation::VariableSvgGenerator.new(font, coordinates)

        # Use named instance if specified
        if options[:instance_index]
          generator.generate_named_instance(options[:instance_index], options)
        else
          generator.generate(options)
        end
      end

      # Check if font is a variable font
      #
      # @param font [TrueTypeFont, OpenTypeFont, Type1Font] Font to check
      # @return [Boolean] True if font has fvar table
      def variable_font?(font)
        # Type 1 fonts are never variable fonts
        return false if font.is_a?(Type1Font)

        font.has_table?("fvar")
      end

      # Preserve variation data from source to target
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      # @param tables [Hash<String, String>] Target tables
      # @param source_format [Symbol] Source format
      # @param target_format [Symbol] Target format
      # @param options [Hash] Preservation options
      # @return [Hash<String, String>] Tables with variation preserved
      def preserve_variation_data(font, tables, source_format, target_format,
options)
        # Case 1: Compatible formats (same outline format) - just copy tables
        if compatible_variation_formats?(source_format, target_format)
          Variation::VariationPreserver.preserve(font, tables, options)

        # Case 2: Different outline formats - convert variation data
        elsif convertible_variation_formats?(source_format, target_format)
          convert_variation_data(font, tables, source_format, target_format,
                                 options)

        # Case 3: Unsupported conversion
        else
          if preserve_variation_option(options)
            raise Fontisan::VariationConversionError,
                  "Cannot preserve variation data for " \
                  "#{source_format} → #{target_format}: the target cannot " \
                  "represent variation. Generate a static instance or pass " \
                  "preserve_variation: false."
          end
          tables
        end
      end

      # Check if formats have compatible variation (same outline format)
      #
      # @param source [Symbol] Source format
      # @param target [Symbol] Target format
      # @return [Boolean] True if compatible
      def compatible_variation_formats?(source, target)
        # Same format (copy operation)
        return true if source == target

        # Same outline format (just packaging change)
        (source == :ttf && target == :woff) ||
          (source == :otf && target == :woff) ||
          (source == :woff && target == :ttf) ||
          (source == :woff && target == :otf) ||
          (source == :ttf && target == :woff2) ||
          (source == :otf && target == :woff2)
      end

      # Check if formats allow variation conversion (different outline formats)
      #
      # @param source [Symbol] Source format
      # @param target [Symbol] Target format
      # @return [Boolean] True if convertible
      def convertible_variation_formats?(source, target)
        # Different outline formats (need variation conversion)
        (source == :ttf && target == :otf) ||
          (source == :otf && target == :ttf)
      end

      # Convert variation data between outline formats
      #
      # The outline strategy has already converted glyph outlines and their
      # variation (gvar tuples → CFF2 blends, or CFF2 blends → gvar tuples).
      # This step verifies that target-format variation data was produced
      # and carries the outline-independent tables (fvar, avar, STAT, and
      # the metrics variation tables) across.
      #
      # @param font [TrueTypeFont, OpenTypeFont] Source font
      # @param tables [Hash<String, String>] Target tables
      # @param source_format [Symbol] Source format
      # @param target_format [Symbol] Target format
      # @param options [Hash] Conversion options
      # @return [Hash<String, String>] Tables with converted variation
      # @raise [Fontisan::VariationConversionError] If the target lacks the
      #   expected variation data
      def convert_variation_data(font, tables, source_format, target_format,
                                 _options)
        unless convertible_variation_formats?(source_format, target_format)
          raise Fontisan::VariationConversionError,
                "Cannot preserve variation data for " \
                "#{source_format} → #{target_format}: the target cannot " \
                "represent variation. Generate a static instance or pass " \
                "preserve_variation: false."
        end

        validate_converted_variation!(font, tables, source_format,
                                      target_format)
        Variation::VariationPreserver.preserve(
          font,
          tables,
          preserve_format_specific: false,
          preserve_metrics: true,
        )
      end

      # Verify the strategy produced variation data in the target outline
      # format.
      #
      # @param font [TrueTypeFont, OpenTypeFont]
      # @param tables [Hash<String, String>]
      # @param source_format [Symbol]
      # @param target_format [Symbol]
      # @raise [Fontisan::VariationConversionError]
      def validate_converted_variation!(font, tables, source_format,
                                        target_format)
        if font.has_table?("CFF ") && !font.has_table?("CFF2") &&
            !font.has_table?("gvar")
          raise Fontisan::VariationConversionError,
                "Cannot preserve variation data for " \
                "#{source_format} → #{target_format}: source has fvar but " \
                "CFF1 outlines, which cannot carry variation; use a CFF2 " \
                "variable font or generate an instance."
        end

        if target_format == :otf && !tables.key?("CFF2")
          raise Fontisan::VariationConversionError,
                "Cannot preserve variation data for " \
                "#{source_format} → #{target_format}: conversion produced " \
                "no CFF2 outline variation data (a CFF1 target cannot " \
                "represent variation)."
        end

        if target_format == :ttf &&
            !(tables.key?("glyf") && tables.key?("gvar"))
          raise Fontisan::VariationConversionError,
                "Cannot preserve variation data for " \
                "#{source_format} → #{target_format}: conversion produced " \
                "no gvar outline variation data."
        end
      end

      # Resolve the preserve_variation option (nil means the auto default,
      # true).
      #
      # @param options [Hash]
      # @return [Boolean]
      def preserve_variation_option(options)
        value = options[:preserve_variation]
        value.nil? || value
      end

      # Load conversion matrix from YAML config
      #
      # @param path [String, nil] Path to config file
      def load_conversion_matrix(path)
        config_path = path || default_conversion_matrix_path

        @conversion_matrix = if File.exist?(config_path)
                               YAML.load_file(config_path)
                             else
                               # Use default inline matrix if file doesn't exist
                               default_conversion_matrix
                             end
      rescue StandardError => e
        warn "Failed to load conversion matrix: #{e.message}"
        @conversion_matrix = default_conversion_matrix
      end

      # Get default conversion matrix path
      #
      # @return [String] Path to conversion matrix config
      def default_conversion_matrix_path
        File.join(
          __dir__,
          "..",
          "config",
          "conversion_matrix.yml",
        )
      end

      # Get default conversion matrix (fallback)
      #
      # @return [Hash] Default conversion matrix
      def default_conversion_matrix
        {
          "conversions" => [
            { "from" => "ttf", "to" => "ttf" },
            { "from" => "otf", "to" => "otf" },
            { "from" => "ttf", "to" => "otf" },
            { "from" => "otf", "to" => "ttf" },
          ],
        }
      end

      # Validate conversion parameters
      #
      # @param font [Object] Font object
      # @param target_format [Symbol] Target format
      # @raise [ArgumentError] If parameters are invalid
      def validate_parameters!(font, target_format)
        raise ArgumentError, "Font cannot be nil" if font.nil?

        # Type1Font uses a different interface (font_dictionary, charstrings, etc.)
        # rather than the SFNT table interface
        is_type1 = font.is_a?(Type1Font)

        unless is_type1 || font.is_a?(SfntSource)
          raise ArgumentError,
                "Font must be an SfntSource instance or a Type1Font"
        end

        unless target_format.is_a?(Symbol)
          raise ArgumentError,
                "target_format must be a Symbol, got: #{target_format.class}"
        end
      end

      # Validate conversion is supported
      #
      # @param source_format [Symbol] Source format
      # @param target_format [Symbol] Target format
      # @raise [Error] If conversion is not supported
      def validate_conversion_supported!(source_format, target_format)
        unless supported?(source_format, target_format)
          available = supported_targets(source_format)
          message = "Conversion from #{source_format} to #{target_format} " \
                    "is not supported."
          message += if available.any?
                       " Available targets for #{source_format}: " \
                                  "#{available.join(', ')}"
                     else
                       " No conversions available from #{source_format}."
                     end
          raise Fontisan::Error, message
        end
      end

      # Select conversion strategy
      #
      # @param source_format [Symbol] Source format
      # @param target_format [Symbol] Target format
      # @return [ConversionStrategy] Selected strategy
      # @raise [Error] If no strategy supports the conversion
      def select_strategy(source_format, target_format)
        strategy = strategies.find do |s|
          s.supports?(source_format, target_format)
        end

        unless strategy
          raise Fontisan::Error,
                "No strategy available for #{source_format} → #{target_format}"
        end

        strategy
      end

      # Detect font format from tables
      #
      # @param font [TrueTypeFont, OpenTypeFont, Type1Font] Font to detect
      # @return [Symbol] Format (:ttf, :otf, or :type1)
      # @raise [Error] If format cannot be detected
      def detect_format(font)
        # Check for Type1Font first (uses different interface)
        return :type1 if font.is_a?(Type1Font)

        # Check for CFF/CFF2 tables (OpenType/CFF)
        if font.has_table?("CFF ") || font.has_table?("CFF2")
          :otf
        # Check for glyf table (TrueType)
        elsif font.has_table?("glyf")
          :ttf
        else
          raise Fontisan::Error,
                "Cannot detect font format: missing both CFF and glyf tables"
        end
      end

      # Cross-format option check. Any user-supplied key that belongs to
      # another strategy (i.e., is valid for some other format) raises
      # immediately — this is what makes `--zlib-level --to woff2` fail
      # predictably.
      #
      # @param strategy [Object] Selected strategy instance
      # @param source_format [Symbol]
      # @param target_format [Symbol]
      # @param options [Hash]
      # @return [void]
      # @raise [ArgumentError] if a user option is declared by another strategy
      # @raise [ArgumentError] if a user option fails type/range validation
      def validate_strategy_options!(strategy, source_format, target_format,
                                     options)
        this_class = strategy.class
        other_classes = self.class::STRATEGY_CLASSES.reject do |k|
          k == this_class
        end
        other_names = other_classes.flat_map do |k|
          k.supported_options.map(&:name)
        end

        conflicts = options.keys.select do |k|
          other_names.include?(k.to_sym)
        end

        if conflicts.any?
          accepted = this_class.supported_options.map(&:name)
          accepted_list = accepted.empty? ? "(none)" : accepted.join(", ")
          raise ArgumentError,
                "Option(s) #{conflicts.map(&:inspect).join(', ')} do not apply " \
                "to #{source_format}→#{target_format} " \
                "(#{this_class.name.split('::').last}). " \
                "Accepted: #{accepted_list}"
        end

        this_class.validate_options!(slice_strategy_options(options, strategy))
      end

      # Slice an options hash to only the keys declared by the given strategy.
      #
      # @param options [Hash]
      # @param strategy [Object]
      # @return [Hash]
      def slice_strategy_options(options, strategy)
        names = strategy.class.supported_options.to_set(&:name)
        options.select { |k, _| names.include?(k.to_sym) }
      end
    end
  end
end
