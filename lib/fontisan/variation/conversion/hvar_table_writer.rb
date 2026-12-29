# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Builds an HVAR table from advance-width deltas expressed in the same
      # region list as the outline variation regions.
      #
      # Used when the source TrueType variable font carries advance-width
      # variation only through gvar phantom points (no HVAR table): CFF2 has
      # no phantom points, so its advance variation must live in HVAR.
      #
      # The layout is the direct (unmapped) form: one ItemVariationData with
      # one item per glyph, advanceWidthMappingOffset = 0 (glyph ID selects
      # the item directly). Deltas are stored as int16 words.
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/hvar
      class HvarTableWriter
        HEADER_SIZE = 20

        # Build an HVAR table.
        #
        # @param regions [RegionSet] shared variation regions
        # @param advance_deltas [Array<Array<Integer>>] per-glyph delta rows
        #   (row length == region count)
        # @return [String, nil] HVAR table bytes, or nil when no advance
        #   variation exists
        def self.build(regions:, advance_deltas:)
          new(regions, advance_deltas).build
        end

        # @param regions [RegionSet]
        # @param advance_deltas [Array<Array<Integer>>]
        def initialize(regions, advance_deltas)
          @regions = regions
          @advance_deltas = advance_deltas
        end

        # @return [String, nil]
        def build
          return nil unless @regions&.size&.positive?
          return nil unless @advance_deltas.any? { |row| row.any?(&:nonzero?) }

          glyph_count = @advance_deltas.length
          if glyph_count > 0xFFFF
            raise Fontisan::VariationConversionError,
                  "HVAR item count #{glyph_count} exceeds uint16"
          end

          validate_deltas!
          store = build_store(glyph_count)
          header = [1, 0].pack("nn")
          header << [HEADER_SIZE].pack("N")
          header << [0, 0, 0].pack("N3")
          header << store
        end

        private

        # Reject deltas outside the int16 range (HVAR stores them as int16).
        def validate_deltas!
          @advance_deltas.each_with_index do |row, glyph_id|
            row.each_with_index do |delta, region_index|
              next if delta >= -32_768 && delta <= 32_767

              raise Fontisan::VariationConversionError,
                    "Advance delta #{delta} for glyph #{glyph_id} region " \
                    "#{region_index} cannot be stored in HVAR (int16 range)"
            end
          end
        end

        # Build the ItemVariationStore (format 1).
        def build_store(glyph_count)
          region_count = @regions.size
          region_list = [@regions.axis_count, region_count].pack("nn")
          @regions.regions.each do |region|
            region.to_axis_triples.each do |start, peak, finish|
              region_list << [f2dot14(start), f2dot14(peak),
                              f2dot14(finish)].pack("s>3")
            end
          end

          # itemCount, wordDeltaCount (all regions as words), regionIndexCount
          item_data = [glyph_count, region_count,
                       region_count].pack("nnn")
          item_data << (0...region_count).to_a.pack("n*")
          @advance_deltas.each do |row|
            item_data << row.map(&:to_i).pack("s>*")
          end

          region_list_offset = 12
          data_offset = region_list_offset + region_list.bytesize
          store = [1].pack("n")
          store << [region_list_offset].pack("N")
          store << [1].pack("n")
          store << [data_offset].pack("N")
          store << region_list
          store << item_data
          store
        end

        # Quantize to F2DOT14.
        def f2dot14(value)
          (value.to_f * 16_384).round.clamp(-16_384, 16_384)
        end
      end
    end
  end
end
