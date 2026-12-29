# frozen_string_literal: true

module Fontisan
  module Subset
    # Main font subsetting engine
    #
    # The [`Builder`](lib/fontisan/subset/builder.rb) class orchestrates the entire
    # subsetting process:
    # 1. Validates input parameters
    # 2. Calculates glyph closure (including composite dependencies)
    # 3. Builds glyph ID mapping (old GID → new GID)
    # 4. Subsets each table according to the selected profile
    # 5. Assembles the final subset font binary
    #
    # The subsetting process ensures that .notdef (GID 0) is always included
    # as the first glyph, as required by the OpenType specification.
    #
    # @example Basic subsetting
    #   font = Fontisan::TrueTypeFont.from_file('font.ttf')
    #   builder = Fontisan::Subset::Builder.new(
    #     font,
    #     [0, 65, 66, 67],  # .notdef, A, B, C
    #     Options.new(profile: 'pdf')
    #   )
    #   subset_data = builder.build
    #
    # @example Subsetting with retain_gids
    #   options = Options.new(profile: 'pdf', retain_gids: true)
    #   builder = Fontisan::Subset::Builder.new(font, glyph_ids, options)
    #   subset_data = builder.build
    #
    # @example Web subsetting with dropped hints
    #   options = Options.new(profile: 'web', drop_hints: true, drop_names: true)
    #   builder = Fontisan::Subset::Builder.new(font, glyph_ids, options)
    #   subset_data = builder.build
    #
    # Reference: [`docs/ttfunk-feature-analysis.md:455-492`](docs/ttfunk-feature-analysis.md:455)
    class Builder
      # Font instance to subset
      # @return [TrueTypeFont, OpenTypeFont]
      attr_reader :font

      # Base set of glyph IDs requested for subsetting
      # @return [Array<Integer>]
      attr_reader :glyph_ids

      # Subsetting options
      # @return [Options]
      attr_reader :options

      # Complete set of glyph IDs after closure calculation
      # @return [Set<Integer>]
      attr_reader :closure

      # Glyph ID mapping (old GID → new GID)
      # @return [GlyphMapping]
      attr_reader :mapping

      # Initialize a new subsetting builder
      #
      # @param font [TrueTypeFont, OpenTypeFont] Font to subset
      # @param glyph_ids [Array<Integer>] Base glyph IDs to include
      # @param options [Options, Hash] Subsetting options
      # @raise [ArgumentError] If parameters are invalid
      #
      # @example
      #   builder = Builder.new(font, [0, 65, 66], Options.new(profile: 'pdf'))
      def initialize(font, glyph_ids, options = {})
        @font = font
        @glyph_ids = Array(glyph_ids)
        @options = options.is_a?(Options) ? options : Options.new(options)
        @closure = nil
        @mapping = nil
      end

      # Build the subset font
      #
      # This is the main entry point that performs the entire subsetting
      # workflow:
      # 1. Validates all input parameters
      # 2. Calculates the glyph closure (composite dependencies)
      # 3. Builds the glyph ID mapping
      # 4. Subsets all required tables
      # 5. Assembles the final font binary
      #
      # @return [String] Binary data of the subset font
      # @raise [ArgumentError] If validation fails
      # @raise [Fontisan::SubsettingError] If subsetting fails
      #
      # @example
      #   subset_binary = builder.build
      #   File.binwrite('subset.ttf', subset_binary)
      def build
        Fontisan::Engine.record_ruby(:subset)
        tables = build_tables
        bytes = assemble_font(tables)
        Validator.new(bytes, mapping: mapping, options: options).validate!
        bytes
      end

      # Build the subset table map without assembling the font binary.
      #
      # Performs closure, glyph mapping and table subsetting and returns
      # the resulting tag => binary data hash. Used by callers (such as
      # [Variation::Subsetter]) that rewrite the table set further before
      # writing a font.
      #
      # @return [Hash{String => String}] subset tables
      def build_tables
        validate_input!
        calculate_closure
        build_mapping
        subset_tables
      end

      private

      # Validate input parameters
      #
      # Ensures that the font, glyph IDs, and options are all valid for
      # subsetting. Checks that required tables exist and that glyph IDs
      # are within valid range.
      #
      # @raise [ArgumentError] If validation fails
      def validate_input!
        raise ArgumentError, "Font cannot be nil" if font.nil?

        unless font.is_a?(SfntSource)
          raise ArgumentError, "Font must be an SfntSource instance"
        end

        # Validate options
        options.validate!

        # Ensure we have at least one glyph ID
        if glyph_ids.empty?
          raise ArgumentError, "At least one glyph ID must be provided"
        end

        # Validate that required tables exist
        validate_required_tables!

        # Validate glyph IDs are within range
        validate_glyph_ids!
      end

      # Validate that required tables exist in the font
      #
      # @raise [Fontisan::MissingTableError] If required tables are missing
      def validate_required_tables!
        required = %w[head hhea maxp]
        required.each do |tag|
          table = font.table(tag)
          next if table

          raise Fontisan::MissingTableError,
                "Required table '#{tag}' not found in font"
        end
      end

      # Validate that all glyph IDs are within valid range
      #
      # @raise [ArgumentError] If any glyph ID is invalid
      def validate_glyph_ids!
        maxp = font.table("maxp")
        num_glyphs = maxp.num_glyphs

        glyph_ids.each do |gid|
          if gid.nil? || gid.negative?
            raise ArgumentError, "Invalid glyph ID: #{gid.inspect}"
          end

          if gid >= num_glyphs
            raise ArgumentError,
                  "Glyph ID #{gid} exceeds font's glyph count " \
                  "(#{num_glyphs})"
          end
        end
      end

      # Calculate glyph closure
      #
      # Uses [`GlyphAccessor`](lib/fontisan/glyph_accessor.rb) to recursively
      # collect all glyphs needed, including component glyphs referenced by
      # composite glyphs. Always ensures GID 0 (.notdef) is included.
      #
      # The closure is stored in the `@closure` instance variable as a Set.
      def calculate_closure
        accessor = Fontisan::GlyphAccessor.new(font)

        # Ensure .notdef (GID 0) is included if specified in options
        base_gids = glyph_ids.dup
        base_gids.unshift(0) if options.include_notdef && !base_gids.include?(0)

        glyphs = if Layout.enabled?(options)
                   # GSUB closure runs on the requested glyphs before glyf
                   # component expansion, matching the Rust engine's path.
                   set = { 0 => true }
                   glyph_ids.each { |g| set[g] = true }
                   gsub = font.table_data["GSUB"]
                   Layout.gsub_closure(gsub, set) if gsub
                   set
                 else
                   base_gids.to_h { |g| [g, true] }
                 end
        apply_table_closures(glyphs)
        @closure = accessor.closure_for(glyphs.keys.sort)
      end

      # Glyph-indexed tables can reference other glyphs (COLR layers, MATH
      # variants/assemblies, sbix dupe records). Only tables that will be
      # written by the active profile participate, so profiles that omit
      # those tables do not pull in extra glyphs.
      def apply_table_closures(glyphs)
        tables = profile_tables
        num_glyphs = font.table("maxp").num_glyphs

        if tables.include?("COLR") && (raw = font.table_data["COLR"])
          TableStrategy::Colr.closure_glyphs(raw, glyphs, num_glyphs)
        end
        if tables.include?("MATH") && (raw = font.table_data["MATH"])
          TableStrategy::MathTable.closure_glyphs(raw, glyphs, num_glyphs)
        end
        if tables.include?("sbix") && (raw = font.table_data["sbix"])
          TableStrategy::Sbix.closure_glyphs(raw, glyphs, num_glyphs)
        end
      end

      # Build glyph mapping
      #
      # Creates a [`GlyphMapping`](lib/fontisan/subset/glyph_mapping.rb)
      # object that maps old glyph IDs to new glyph IDs. The mapping respects
      # the `retain_gids` option:
      # - Compact mode (retain_gids: false): Sequential renumbering
      # - Retain mode (retain_gids: true): Preserve original GIDs
      #
      # The mapping is stored in the `@mapping` instance variable.
      def build_mapping
        @mapping = GlyphMapping.new(
          closure.to_a,
          retain_gids: options.retain_gids,
        )
      end

      # Subset all tables according to profile
      #
      # For each table specified in the subsetting profile, performs
      # table-specific subsetting operations using [`TableSubsetter`](lib/fontisan/subset/table_subsetter.rb).
      # Tables not in the profile are excluded from the subset font.
      #
      # @return [Hash<String, String>] Hash of table tag => binary data
      # @raise [Fontisan::SubsettingError] If table subsetting fails
      def subset_tables
        subset = {}

        # Create table subsetter
        subsetter = TableSubsetter.new(font, mapping, options)
        if subsetter.respond_to?(:state)
          subsetter.state.axis_selection = axis_selection
        end

        profile_tables.each do |tag|
          begin
            table = resolve_table(tag)
            next unless table

            bytes = subsetter.subset_table(tag, table)
          rescue Fontisan::SubsettingError
            raise
          rescue StandardError => e
            raise Fontisan::SubsettingError,
                  "Failed to subset table '#{tag}': #{e.message}"
          end
          # Strategies return nil when the table has no content left in the
          # subset (e.g. every kern pair or COLR base glyph was dropped).
          next if bytes.nil?

          subset[tag] = bytes
        end

        subset
      end

      # Resolve the requested variation axis selection.
      #
      # @return [Variation::Subsetting::AxisSelection, nil] nil when all
      #   axes are retained (or no axes were requested)
      def axis_selection
        requested = Array(options.axes).map(&:to_s).reject(&:empty?)
        return nil if requested.empty?

        fvar_raw = font.table_data("fvar")
        unless fvar_raw
          raise ArgumentError,
                "Cannot subset axes: font has no fvar table"
        end

        selection = Variation::Subsetting::AxisSelection.from_fvar(
          fvar_raw, requested
        )
        if selection.keep_indices.empty?
          raise ArgumentError,
                "None of the requested axes (#{requested.join(', ')}) exist in the font"
        end

        selection
      end

      # The profile's table list, memoized so closure calculation and table
      # subsetting agree on which tables are active.
      def profile_tables
        @profile_tables ||= if Layout.enabled?(options)
                              Layout.web_profile_tables
                            else
                              Profile.for_name(options.profile)
                            end
      end

      # Resolve a profile tag to the value handed to its strategy. Parsed
      # tables are used when a parser exists; raw bytes cover tables that
      # only have a binary strategy (vhea, kern, BASE, JSTF, VORG, MATH...).
      def resolve_table(tag)
        if tag == "GDEF" && Layout.enabled?(options)
          font.table_data[tag]
        else
          font.table(tag) || font.table_data[tag]
        end
      end

      # Assemble final font
      #
      # Builds the complete font binary from subset tables, including:
      # - Offset table (font directory)
      # - Table directory entries
      # - Table data
      # - Proper padding and checksums
      #
      # @param tables [Hash<String, String>] Table tag => binary data
      # @return [String] Complete font binary
      def assemble_font(tables)
        # Determine sfnt version based on font type
        sfnt_version = determine_sfnt_version(tables)

        # Use FontWriter to assemble the complete font
        FontWriter.write_font(tables, sfnt_version: sfnt_version,
                                      alphabetical: variable_tables?(tables))
      end

      # True when the subset contains a variable font's axis table.
      def variable_tables?(tables)
        tables.key?("fvar")
      end

      # Determine the sfnt version for the font
      #
      # @param tables [Hash<String, String>] Table tag => binary data
      # @return [Integer] sfnt version number
      def determine_sfnt_version(tables)
        # If font has CFF or CFF2 table, use OpenType version
        if tables.key?("CFF ") || tables.key?("CFF2")
          0x4F54544F # 'OTTO' for OpenType/CFF
        else
          0x00010000 # 1.0 for TrueType
        end
      end
    end
  end
end
