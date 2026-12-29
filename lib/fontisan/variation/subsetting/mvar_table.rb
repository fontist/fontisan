# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Reader and axis-pruning writer for the MVAR table.
      #
      # Layout:
      #   uint32 version (16.16 fixed)
      #   uint16 reserved
      #   uint16 valueRecordSize
      #   uint16 valueRecordCount
      #   uint16 itemVariationStoreOffset
      #   ValueRecord valueRecords[valueRecordCount]
      #   ItemVariationStore store
      #
      # MVAR has no glyph-indexed data, so glyph subsetting leaves it
      # untouched. Axis pruning filters the ItemVariationStore regions.
      class MvarTable
        HEADER_SIZE = 12

        # @return [String] raw table bytes
        attr_reader :raw

        # @return [Integer] raw version word
        attr_reader :version

        # @return [Integer]
        attr_reader :reserved, :value_record_size, :value_record_count,
                    :item_variation_store_offset

        # @param raw [String] raw MVAR bytes
        def initialize(raw)
          @raw = raw.to_s.b
          if @raw.bytesize < HEADER_SIZE
            raise CorruptedVariationDataError.new(
              table: "MVAR", details: "table shorter than header",
            )
          end

          @version, @reserved, @value_record_size, @value_record_count,
            @item_variation_store_offset =
            @raw.byteslice(0, HEADER_SIZE).unpack("Nnnnn")
        end

        # @return [String] raw bytes of the value record array
        def value_records_bytes
          size = @value_record_count * @value_record_size
          bytes = @raw.byteslice(HEADER_SIZE, size)
          if bytes.nil? || bytes.bytesize < size
            raise CorruptedVariationDataError.new(
              table: "MVAR", details: "value records truncated",
            )
          end

          bytes
        end

        # Prune the variation store for +axis_selection+.
        #
        # @param axis_selection [AxisSelection, nil] defaults to identity
        # @return [String] rebuilt MVAR bytes (raw when no axes removed)
        def subset(axis_selection = nil)
          return @raw if axis_selection.nil? || axis_selection.identity?
          return @raw if @item_variation_store_offset.zero?

          store = ItemVariationStore.parse(@raw.byteslice(@item_variation_store_offset..))
          pruned = store.prune_axes(axis_selection)
          records = value_records_bytes
          new_offset = HEADER_SIZE + records.bytesize
          if new_offset > 0xFFFF
            raise SubsettingError, "MVAR value records exceed Offset16 range"
          end

          io = +"".b
          io << [@version, @reserved, @value_record_size,
                 @value_record_count, new_offset].pack("Nnnnn")
          io << records
          io << pruned
          io
        end

        # Merge similar regions in the ItemVariationStore and rewrite the
        # table. Value records are unchanged because item row order is
        # preserved.
        #
        # @param threshold [Float] normalized F2DOT14 tolerance
        # @return [Array(String, Integer)] rebuilt MVAR bytes and number of
        #   regions removed (raw bytes and 0 when nothing merges)
        def simplify_regions(threshold: 0.0)
          return [@raw, 0] if @item_variation_store_offset.zero?

          store = ItemVariationStore.parse(
            @raw.byteslice(@item_variation_store_offset..),
          )
          new_store, dropped = store.simplify_regions(threshold: threshold)
          return [@raw, 0] if dropped.zero?

          records = value_records_bytes
          new_offset = HEADER_SIZE + records.bytesize
          if new_offset > 0xFFFF
            raise SubsettingError, "MVAR value records exceed Offset16 range"
          end

          io = +"".b
          io << [@version, @reserved, @value_record_size,
                 @value_record_count, new_offset].pack("Nnnnn")
          io << records
          io << new_store
          [io, dropped]
        end
      end
    end
  end
end
