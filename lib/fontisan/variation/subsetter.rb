# frozen_string_literal: true

module Fontisan
  module Variation
    # Subset variable fonts while preserving variation
    #
    # This class enables subsetting operations on variable fonts while
    # maintaining variation capabilities. It can subset by glyphs, axes,
    # or both, and includes validation to ensure the resulting subset
    # remains a valid variable font.
    #
    # Subsetting operations:
    # 1. Glyph subsetting - Keep only specified glyphs with their variations
    # 2. Axis subsetting - Keep only specified axes
    # 3. Region simplification - Deduplicate and merge similar regions
    # 4. Validation - Ensure subset integrity
    #
    # @example Subset to specific glyphs
    #   subsetter = Fontisan::Variation::Subsetter.new(font)
    #   result = subsetter.subset_glyphs([0, 1, 2, 3])
    #
    # @example Subset to specific axes
    #   subsetter = Fontisan::Variation::Subsetter.new(font)
    #   result = subsetter.subset_axes(["wght", "wdth"])
    class Subsetter
      include TableAccessor

      # @return [TrueTypeFont, OpenTypeFont] Font being subset
      attr_reader :font

      # @return [Validator] Validation utility
      attr_reader :validator

      # @return [Hash] Subsetter options
      attr_reader :options

      # @return [Hash] Last operation report
      attr_reader :report

      # Initialize subsetter
      #
      # @param font [TrueTypeFont, OpenTypeFont] Variable font to subset
      # @param options [Hash] Subsetter options
      # @option options [Boolean] :validate Validate before/after subsetting (default: true)
      # @option options [Boolean] :optimize Optimize after subsetting (default: true)
      # @option options [Float] :region_threshold Region similarity threshold (default: 0.01)
      # @option options [String] :profile Subset profile used for glyph subsetting
      #   (default: "web")
      def initialize(font, options = {})
        @font = font
        @validator = Validator.new(font)
        @options = {
          validate: true,
          optimize: true,
          region_threshold: 0.01,
          profile: "web",
          layout_subset: true,
        }.merge(options)
        @report = {}
        @variation_tables = {}
      end

      # Subset glyphs while preserving variation
      #
      # Filters variation data to keep only specified glyphs.
      #
      # @param glyph_ids [Array<Integer>] Glyph IDs to keep
      # @return [Hash] Subset result with :tables and :report
      def subset_glyphs(glyph_ids)
        validate_input if @options[:validate]

        original_count = get_glyph_count
        builder = Subset::Builder.new(@font, Array(glyph_ids), glyph_subset_options)
        tables = builder.build_tables
        subset_count = builder.mapping.size

        @report = {
          operation: :subset_glyphs,
          original_glyph_count: original_count,
          subset_glyph_count: subset_count,
          glyphs_removed: original_count - subset_count,
        }
        mark_present_variation_tables(tables)

        validate_output(tables) if @options[:validate]

        { tables: tables, report: @report }
      end

      # Filter to specific axes
      #
      # Removes unused axes and updates all variation tables.
      #
      # @param axis_tags [Array<String>] Axis tags to keep (e.g., ["wght", "wdth"])
      # @return [Hash] Subset result with :tables and :report
      def subset_axes(axis_tags)
        validate_input if @options[:validate]

        raw_fvar = raw_table(@font.table_data, "fvar")
        unless raw_fvar
          return { tables: @font.table_data.dup,
                   report: { error: "No fvar table" } }
        end

        fvar = Subsetting::FvarTable.new(raw_fvar)
        all_tags = fvar.axis_tags
        requested = Array(axis_tags).map(&:to_s)
        keep_indices = all_tags.each_index.select do |index|
          requested.include?(all_tags[index])
        end
        if keep_indices.empty?
          raise ArgumentError,
                "None of the requested axes (#{requested.join(', ')}) exist in the font"
        end

        selection = Subsetting::AxisSelection.new(all_tags, keep_indices)
        @report = {
          operation: :subset_axes,
          original_axis_count: all_tags.length,
          subset_axis_count: keep_indices.length,
          axes_removed: all_tags.length - keep_indices.length,
          removed_axes: selection.dropped_axis_tags,
        }

        tables = @font.table_data.dup
        unless selection.identity?
          apply_axis_subset(tables, fvar, selection)
        end
        mark_axis_variation_tables(tables)

        validate_output(tables) if @options[:validate]

        { tables: tables, report: @report }
      end

      # Simplify regions within threshold
      #
      # Merges similar regions in HVAR/VVAR/MVAR/CFF2 variation stores.
      #
      # @param threshold [Float] Similarity threshold (default: from options)
      # @return [Hash] Simplification result with :tables and :report
      def simplify_regions(threshold: nil)
        threshold ||= @options[:region_threshold]

        @report = {
          operation: :simplify_regions,
          threshold: threshold,
          regions_deduplicated: 0,
        }

        tables = @font.table_data.dup
        deduplicated = 0

        %w[HVAR VVAR].each do |tag|
          raw = raw_table(tables, tag)
          next unless raw

          bytes, dropped = Subsetting::MetricsTable.new(tag, raw)
            .simplify_regions(threshold: threshold)
          tables[tag] = bytes
          deduplicated += dropped
          @report[:"#{tag.downcase}_updated"] = true if dropped.positive?
        end

        if (raw = raw_table(tables, "MVAR"))
          bytes, dropped = Subsetting::MvarTable.new(raw)
            .simplify_regions(threshold: threshold)
          tables["MVAR"] = bytes
          deduplicated += dropped
          @report[:mvar_updated] = true if dropped.positive?
        end

        if (raw = raw_table(tables, "CFF2"))
          begin
            bytes, dropped = Subsetting::Cff2Table.new(raw)
              .simplify_regions(threshold: threshold)
            if dropped.positive?
              tables["CFF2"] = bytes
              deduplicated += dropped
              @report[:cff2_updated] = true
            end
            @report[:cff2_optimized] = true
          rescue SubsettingError => e
            # Shared-subroutine blends may not be mergeable across contexts;
            # leaving the CFF2 store intact is always valid.
            @report[:cff2_optimized] = false
            @report[:cff2_simplify_note] = e.message
          end
        end

        @report[:regions_deduplicated] = deduplicated

        validate_output(tables) if @options[:validate]

        { tables: tables, report: @report }
      end

      # Combined subset operation
      #
      # Performs multiple subsetting operations in sequence.
      #
      # @param glyphs [Array<Integer>, nil] Glyph IDs to keep (nil = all)
      # @param axes [Array<String>, nil] Axis tags to keep (nil = all)
      # @param simplify [Boolean] Simplify regions after subsetting
      # @return [Hash] Combined result with :tables and :report
      def subset(glyphs: nil, axes: nil, simplify: true)
        # Don't validate input here - let sub-methods handle it
        # to avoid multiple validations

        steps = []
        tables = @font.table_data.dup

        # Step 1: Subset glyphs if specified
        if glyphs
          subsetter = Subsetter.new(@font, @options)
          glyph_result = subsetter.subset_glyphs(glyphs)
          tables = glyph_result[:tables]
          steps << { step: :subset_glyphs, report: glyph_result[:report] }
        end

        # Step 2: Subset axes if specified
        if axes
          temp_font = create_temp_font(tables)
          axis_subsetter = Subsetter.new(temp_font, @options)
          axis_result = axis_subsetter.subset_axes(axes)
          tables = axis_result[:tables]
          steps << { step: :subset_axes, report: axis_result[:report] }
        end

        # Step 3: Simplify regions if requested
        if simplify && @options[:optimize]
          temp_font = create_temp_font(tables)
          region_subsetter = Subsetter.new(temp_font, @options)
          simplify_result = region_subsetter.simplify_regions
          tables = simplify_result[:tables]
          steps << { step: :simplify_regions, report: simplify_result[:report] }
        end

        # Create combined report
        @report = {
          operation: :combined_subset,
          steps: steps,
        }

        # Validate final output if requested
        if @options[:validate]
          validate_output(tables)
        end

        { tables: tables, report: @report }
      end

      private

      # Apply the axis pruning to every variation table present in +tables+.
      def apply_axis_subset(tables, fvar, selection)
        keep = selection.keep_indices
        dropped_tags = selection.dropped_axis_tags
        glyph_order = Subsetting::GlyphOrder.identity(get_glyph_count)

        tables["fvar"] = fvar.subset_axes(keep)

        if (raw = raw_table(tables, "avar"))
          tables["avar"] = Subsetting::AvarTable.new(raw).subset_axes(keep)
        end

        if (raw = raw_table(tables, "STAT"))
          tables["STAT"] = Subsetting::StatTable.new(raw).prune_axes(dropped_tags)
        end

        if (raw = raw_table(tables, "gvar"))
          tables["gvar"] = Subsetting::GvarTable.new(raw).subset(
            glyph_order, axis_selection: selection
          )
        end

        if (raw = raw_table(tables, "cvar"))
          tables["cvar"] = Subsetting::CvarTable.new(raw).subset(selection)
        end

        %w[HVAR VVAR].each do |tag|
          raw = raw_table(tables, tag)
          next unless raw

          tables[tag] = Subsetting::MetricsTable.new(tag, raw).subset(
            glyph_order, axis_selection: selection
          )
        end

        if (raw = raw_table(tables, "MVAR"))
          tables["MVAR"] = Subsetting::MvarTable.new(raw).subset(selection)
        end

        if (raw = raw_table(tables, "CFF2"))
          tables["CFF2"] = Subsetting::Cff2Table.new(raw).subset(
            axis_selection: selection,
          )
        end
      end

      # Record which variation tables were retained in glyph subsetting.
      def mark_present_variation_tables(tables)
        {
          "gvar" => :gvar_updated,
          "CFF2" => :cff2_updated,
          "HVAR" => :hvar_updated,
          "VVAR" => :vvar_updated,
          "MVAR" => :mvar_updated,
          "fvar" => :fvar_updated,
          "avar" => :avar_updated,
          "STAT" => :stat_updated,
          "cvar" => :cvar_updated,
        }.each do |tag, key|
          @report[key] = true if @font.has_table?(tag) && tables.key?(tag)
        end
      end

      # Record which variation tables were updated by axis pruning.
      def mark_axis_variation_tables(tables)
        {
          "fvar" => :fvar_updated,
          "avar" => :avar_updated,
          "STAT" => :stat_updated,
          "gvar" => :gvar_updated,
          "cvar" => :cvar_updated,
          "HVAR" => :hvar_updated,
          "VVAR" => :vvar_updated,
          "MVAR" => :mvar_updated,
          "CFF2" => :cff2_updated,
        }.each do |tag, key|
          @report[key] = true if raw_table(tables, tag)
        end
      end

      # Raw table bytes from a table hash.
      def raw_table(tables, tag)
        tables[tag]
      end

      # Options passed to Subset::Builder for glyph subsetting.
      def glyph_subset_options
        Subset::Options.new(
          profile: @options.fetch(:profile, "web"),
          layout_subset: @options.fetch(:layout_subset, true),
          retain_gids: @options.fetch(:retain_gids, false),
          drop_hints: @options.fetch(:drop_hints, false),
          drop_names: @options.fetch(:drop_names, false),
          unicode_ranges: @options.fetch(:unicode_ranges, true),
        )
      end

      # Validate input font
      # @raise [InvalidVariationDataError] If font is invalid
      def validate_input
        result = @validator.validate
        return if result[:valid]

        errors = result[:errors].join(", ")
        raise InvalidVariationDataError.new(
          message: "Invalid input font: #{errors}",
          details: { validation_errors: result[:errors] },
        )
      end

      # Validate output tables
      #
      # @param tables [Hash] Output tables
      def validate_output(tables)
        temp_font = create_temp_font(tables)
        validator = Validator.new(temp_font)
        result = validator.validate

        @report[:validation] = result

        unless result[:valid]
          @report[:validation_errors] = result[:errors]
        end
      end

      # Get glyph count from maxp table
      #
      # @return [Integer] Glyph count
      def get_glyph_count
        maxp = variation_table("maxp")
        return maxp.num_glyphs if maxp.respond_to?(:num_glyphs)

        raw = @font.table_data("maxp")
        raw && raw.bytesize >= 6 ? raw.byteslice(4, 2).unpack1("n") : 0
      end

      # Create a font wrapper backed by raw tables for follow-up operations
      # and validation.
      #
      # @param tables [Hash] Table data
      # @return [TrueTypeFont, OpenTypeFont] Font built from +tables+
      def create_temp_font(tables)
        klass = if tables.key?("CFF ") || tables.key?("CFF2")
                  OpenTypeFont
                else
                  TrueTypeFont
                end
        klass.from_tables(tables)
      end
    end
  end
end
