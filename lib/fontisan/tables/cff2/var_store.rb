# frozen_string_literal: true

module Fontisan
  module Tables
    class Cff2
      # The CFF2 VariationStore (Top DICT operator 24): an ItemVariationStore
      # whose region list and ItemVariationData region indexes give the
      # blend scalars each `vsindex` selects.
      #
      # Reference: OpenType spec, Item Variation Store.
      class VarStore
        # @return [Array<Array<Hash>>] regions[region][axis] with :start,
        #   :peak and :end F2DOT14 values as floats
        attr_reader :regions

        # @return [Array<Array<Integer>>] region indexes per ItemVariationData
        attr_reader :item_region_indices

        # Parse the length-prefixed ItemVariationStore at +offset+ within
        # +data+: a uint16 length followed by the store bytes.
        #
        # @param data [String] CFF2 table bytes
        # @param offset [Integer] offset of the store from the table start
        # @return [VarStore]
        def self.read(data, offset)
          raise CorruptedTableError, "Invalid CFF2 variation store offset: #{offset}" if offset.negative? || offset + 2 > data.bytesize

          length = u16(data, offset)
          store_start = offset + 2
          if store_start + length > data.bytesize
            raise CorruptedTableError, "CFF2 variation store runs past the table"
          end

          store = data.byteslice(store_start, length)
          format = u16(store, 0)
          unless format == 1
            raise CorruptedTableError, "Invalid CFF2 variation store format: #{format}"
          end

          region_list_offset = u32(store, 2)
          data_count = u16(store, 6)
          data_offsets = Array.new(data_count) { |i| u32(store, 8 + (i * 4)) }

          regions = parse_region_list(store, region_list_offset)
          item_region_indices = data_offsets.map do |relative|
            parse_item_data(store, relative)
          end
          new(regions, item_region_indices)
        rescue CorruptedTableError
          raise
        rescue StandardError => e
          raise CorruptedTableError, "Failed to parse CFF2 variation store: #{e.message}"
        end

        def self.parse_region_list(data, base)
          axis_count = u16(data, base)
          region_count = u16(data, base + 2)
          pos = base + 4
          Array.new(region_count) do
            Array.new(axis_count) do
              axis = {
                start: f2dot14(data, pos),
                peak: f2dot14(data, pos + 2),
                end: f2dot14(data, pos + 4),
              }
              pos += 6
              axis
            end
          end
        end
        private_class_method :parse_region_list

        # The region indexes of one ItemVariationData subtable. Only the
        # region list is needed for blend scalars: the deltas live in the
        # charstrings.
        def self.parse_item_data(data, base)
          _item_count = u16(data, base)
          _word_delta_count = u16(data, base + 2)
          region_index_count = u16(data, base + 4)
          slice_bytes(data, base + 6, region_index_count * 2)
          Array.new(region_index_count) { |i| u16(data, base + 6 + (i * 2)) }
        end
        private_class_method :parse_item_data

        def initialize(regions, item_region_indices)
          @regions = regions
          @item_region_indices = item_region_indices
        end

        # Number of regions selected by an ItemVariationData subtable.
        def region_count(store_index)
          item_indices(store_index).length
        end

        # Blend scalars for the regions of +store_index+ at +coords+
        # (defaulting to the default location, all axes zero).
        def scalars(store_index, coords = nil)
          item_indices(store_index).map do |index|
            region_scalar(regions[index], coords)
          end
        end

        # Region indexes of +store_index+; a negative or out-of-range index
        # selects no regions (matching the CFF2 parser, no Ruby wrap-around).
        def item_indices(store_index)
          index = store_index.to_i
          return [] if index.negative?

          item_region_indices[index] || []
        end
        private :item_indices

        # Scalar of one region at normalized coordinates.
        def region_scalar(region_axes, coords)
          return 0.0 unless region_axes

          scalar = 1.0
          region_axes.each_with_index do |axis, i|
            peak = axis[:peak]
            next if peak.zero?

            coord = coords ? (coords[i] || 0.0) : 0.0
            next if coord == peak

            start = axis[:start]
            stop = axis[:end]
            next if start > peak || peak > stop || (start.negative? && stop.positive?)
            return 0.0 if coord < start || coord > stop

            scalar *= if coord < peak
                        (coord - start) / (peak - start)
                      else
                        (stop - coord) / (stop - peak)
                      end
            return 0.0 if scalar.zero?
          end
          scalar
        end

        def self.slice_bytes(data, pos, length)
          raise CorruptedTableError, "Unexpected end of CFF2 variation store" if pos.negative? || length.negative? || pos + length > data.bytesize

          data.byteslice(pos, length)
        end
        private_class_method :slice_bytes

        def self.u16(data, pos)
          slice_bytes(data, pos, 2).unpack1("n")
        end
        private_class_method :u16

        def self.u32(data, pos)
          slice_bytes(data, pos, 4).unpack1("N")
        end
        private_class_method :u32

        def self.f2dot14(data, pos)
          slice_bytes(data, pos, 2).unpack1("s>") / 16384.0
        end
        private_class_method :f2dot14
      end
    end
  end
end
