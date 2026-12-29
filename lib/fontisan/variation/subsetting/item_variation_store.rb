# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Reader, axis pruner and writer for the ItemVariationStore structure
      # used by HVAR, VVAR, MVAR and CFF2.
      #
      # Layout (format 1):
      #   uint16 format
      #   uint32 variationRegionListOffset
      #   uint16 itemVariationDataCount
      #   uint32 itemVariationDataOffsets[itemVariationDataCount]
      #
      # VariationRegionList:
      #   uint16 axisCount
      #   uint16 regionCount
      #   RegionAxisCoordinates regions[regionCount][axisCount]
      #
      # ItemVariationData:
      #   uint16 itemCount
      #   uint16 wordDeltaCount  (bit 15: LONG_WORDS)
      #   uint16 regionIndexCount
      #   uint16 regionIndexes[regionIndexCount]
      #   DeltaSet deltaSets[itemCount]
      class ItemVariationStore
        LONG_WORDS = 0x8000
        WORD_COUNT_MASK = 0x7FFF
        REGION_COORD_BYTES = 6

        # Parsed ItemVariationData subtable.
        class ItemData
          # @return [Integer]
          attr_reader :item_count, :word_delta_count, :region_indices

          # @return [Array<Array<Integer>>] decoded delta rows
          attr_reader :delta_rows

          # @param item_count [Integer]
          # @param word_delta_count [Integer] raw value (LONG_WORDS flag kept)
          # @param region_indices [Array<Integer>]
          # @param delta_rows [Array<Array<Integer>>]
          def initialize(item_count, word_delta_count, region_indices, delta_rows)
            @item_count = item_count
            @word_delta_count = word_delta_count
            @region_indices = region_indices
            @delta_rows = delta_rows
          end

          # @return [Boolean] true when deltas use 32-bit "long words"
          def long_words?
            (@word_delta_count & LONG_WORDS) != 0
          end

          # @return [Integer] number of high-resolution deltas per row
          def word_count
            @word_delta_count & WORD_COUNT_MASK
          end

          # Build a pruned copy for the given region remapping.
          #
          # Region-index positions whose region was dropped are removed
          # from every delta row. Kept word deltas are placed first to
          # preserve the word/long byte layout.
          #
          # @param region_map [Array<Integer, nil>] old region -> new or nil
          # @return [ItemData]
          def prune_regions(region_map)
            kept = @region_indices.each_with_index.filter_map do |region_index, pos|
              new_index = region_map[region_index]
              new_index.nil? ? nil : [pos, new_index]
            end
            high, low = kept.partition { |pos, _| pos < word_count }
            ordered = high + low
            positions = ordered.map(&:first)
            new_indices = ordered.map(&:last)
            new_rows = @delta_rows.map { |row| positions.map { |p| row[p] } }
            new_word_count = high.length
            new_header = (long_words? ? LONG_WORDS : 0) | new_word_count
            ItemData.new(@item_count, new_header, new_indices, new_rows)
          end

          # Serialize this subtable.
          #
          # @return [String]
          def to_binary
            io = +"".b
            io << [@item_count, @word_delta_count, @region_indices.length].pack("nnn")
            io << @region_indices.pack("n*") if @region_indices.any?
            @delta_rows.each do |row|
              io << encode_row(row)
            end
            io
          end

          private

          def encode_row(row)
            return "".b if @region_indices.empty?

            count = word_count
            long = long_words?
            bytes = +"".b
            row.each_with_index do |value, index|
              bytes << if index < count
                         (long ? [value].pack("l>") : [value].pack("s>"))
                       else
                         (long ? [value].pack("s>") : [value].pack("c"))
                       end
            end
            bytes
          end
        end

        # @return [String] raw store bytes (without any CFF2 length prefix)
        attr_reader :raw

        # @return [Integer] axis count from the region list
        attr_reader :axis_count

        # @return [Array<Array<Array<Integer>>>] regions as [start, peak, end]
        #   raw F2DOT14 integers per axis
        attr_reader :regions

        # @return [Array<ItemData>]
        attr_reader :item_data

        # Parse an ItemVariationStore from +raw+.
        #
        # @param raw [String] ItemVariationStore bytes (format 1)
        # @return [ItemVariationStore]
        def self.parse(raw)
          bytes = raw.to_s.b
          if bytes.bytesize < 8
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore", details: "store header truncated",
            )
          end

          format, region_list_offset, data_count = bytes.byteslice(0, 8).unpack("nNn")
          unless format == 1
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore",
              details: "unsupported format #{format}",
            )
          end

          header_size = 8 + (data_count * 4)
          if bytes.bytesize < header_size
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore", details: "data offsets truncated",
            )
          end

          data_offsets = bytes.byteslice(8, data_count * 4).to_s.unpack("N*")
          axis_count, regions = parse_region_list(bytes, region_list_offset)
          region_list_end = region_list_offset + 4 +
            (regions.length * axis_count * REGION_COORD_BYTES)
          item_data = []
          extent = [header_size, region_list_end].max
          data_offsets.each do |offset|
            data, data_end = parse_item_data(bytes, offset)
            item_data << data
            extent = data_end if data_end > extent
          end
          if extent > bytes.bytesize
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore", details: "store runs past its data",
            )
          end

          new(bytes.byteslice(0, extent), axis_count, regions, item_data)
        end

        def self.parse_region_list(bytes, offset)
          if offset + 4 > bytes.bytesize
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore", details: "region list truncated",
            )
          end

          axis_count, region_count = bytes.byteslice(offset, 4).unpack("nn")
          region_bytes = region_count * axis_count * REGION_COORD_BYTES
          if offset + 4 + region_bytes > bytes.bytesize
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore", details: "region records truncated",
            )
          end

          values = bytes.byteslice(offset + 4, region_bytes).to_s.unpack("s>*")
          regions = values.each_slice(axis_count * 3).map do |region_values|
            region_values.each_slice(3).to_a
          end
          [axis_count, regions]
        end
        private_class_method :parse_region_list

        def self.parse_item_data(bytes, offset)
          if offset + 6 > bytes.bytesize
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore",
              details: "item variation data truncated",
            )
          end

          item_count, word_delta_count, region_index_count =
            bytes.byteslice(offset, 6).unpack("nnn")
          pos = offset + 6
          if pos + (region_index_count * 2) > bytes.bytesize
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore",
              details: "region indexes truncated",
            )
          end

          region_indices = bytes.byteslice(pos, region_index_count * 2)
            .to_s.unpack("n*")
          pos += region_index_count * 2

          long_words = (word_delta_count & LONG_WORDS) != 0
          word_count = word_delta_count & WORD_COUNT_MASK
          if word_count > region_index_count
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore",
              details: "word delta count exceeds region index count",
            )
          end

          big = long_words ? 4 : 2
          small = long_words ? 2 : 1
          word_bytes = word_count * big
          small_count = region_index_count - word_count
          small_bytes = small_count * small
          row_size = word_bytes + small_bytes
          if pos + (item_count * row_size) > bytes.bytesize
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore", details: "delta sets truncated",
            )
          end

          rows = Array.new(item_count) do |i|
            row_start = pos + (i * row_size)
            words = if word_count.zero?
                      []
                    else
                      bytes.byteslice(row_start, word_bytes).unpack(long_words ? "l>*" : "s>*")
                    end
            smalls = if small_count.zero?
                       []
                     else
                       bytes.byteslice(row_start + word_bytes, small_bytes)
                         .unpack(long_words ? "s>*" : "c*")
                     end
            words + smalls
          end
          [ItemData.new(item_count, word_delta_count, region_indices, rows),
           pos + (item_count * row_size)]
        end
        private_class_method :parse_item_data

        # @param raw [String]
        # @param axis_count [Integer]
        # @param regions [Array<Array<Array<Integer>>>]
        # @param item_data [Array<ItemData>]
        def initialize(raw, axis_count, regions, item_data)
          @raw = raw
          @axis_count = axis_count
          @regions = regions
          @item_data = item_data
        end

        # Return the store unchanged; provided for symmetry with pruning.
        #
        # @return [String]
        def to_binary
          self.class.build(@regions, @item_data, axis_count: @axis_count)
        end

        # Prune the region list and item data for +axis_selection+.
        #
        # Removed axes are pinned at their default (zero). A region that
        # varies along a removed axis has a zero scalar at that default and
        # is dropped; surviving regions lose the removed axis coordinates.
        # Delta rows lose the corresponding values so the reconstructed
        # store evaluates identically on the retained design space.
        #
        # @param axis_selection [AxisSelection]
        # @return [String] rebuilt ItemVariationStore bytes (or original
        #   bytes when no axes are removed)
        def prune_axes(axis_selection)
          return @raw if axis_selection.identity?

          unless axis_selection.old_axis_count == @axis_count
            raise CorruptedVariationDataError.new(
              table: "ItemVariationStore",
              details: "region axis count #{@axis_count} does not match " \
                       "fvar axis count #{axis_selection.old_axis_count}",
            )
          end

          region_map = []
          new_regions = []
          @regions.each_with_index do |region, _index|
            projected = axis_selection.project_region(region)
            if projected.nil?
              region_map << nil
            else
              region_map << new_regions.length
              new_regions << projected
            end
          end

          new_item_data = @item_data.map { |data| data.prune_regions(region_map) }
          self.class.build(new_regions, new_item_data,
                           axis_count: axis_selection.new_axis_count)
        end

        # Keep only the delta-set items referenced by +used_pairs+.
        #
        # Outer ItemVariationData subtables with no referenced item are
        # dropped and outer/inner indexes are renumbered. Used pairs must
        # exist in the store.
        #
        # @param used_pairs [Array<Array(Integer, Integer)>] [outer, inner]
        # @return [Array(String, Hash)] rebuilt store bytes and a remapping
        #   from old [outer, inner] to new [outer, inner]
        def prune_items(used_pairs)
          grouped = Hash.new { |hash, key| hash[key] = [] }
          used_pairs.each { |outer, inner| grouped[outer.to_i] << inner.to_i }

          new_item_data = []
          outer_map = {}
          inner_maps = {}
          @item_data.each_with_index do |data, old_outer|
            inners = grouped[old_outer]
            next if inners.empty?

            sorted = inners.uniq.sort
            new_outer = new_item_data.length
            outer_map[old_outer] = new_outer
            inner_map = {}
            sorted.each_with_index { |old_inner, new_inner| inner_map[old_inner] = new_inner }
            inner_maps[old_outer] = inner_map
            rows = sorted.map { |inner| data.delta_rows[inner] }
            new_item_data << ItemData.new(sorted.length, data.word_delta_count,
                                          data.region_indices, rows)
          end

          remap = {}
          used_pairs.each do |outer, inner|
            old_outer = outer.to_i
            old_inner = inner.to_i
            new_outer = outer_map[old_outer]
            new_inner = inner_maps[old_outer]&.[](old_inner)
            remap[[old_outer, old_inner]] = [new_outer, new_inner] if new_outer && new_inner
          end

          bytes = self.class.build(@regions, new_item_data, axis_count: @axis_count)
          [bytes, remap]
        end

        # Merge variation regions that match within +threshold+ (in
        # normalized F2DOT14 units) and sum their delta rows.
        #
        # Item row counts and outer/inner indexes are unchanged, so maps
        # and MVAR value records remain valid. Returns the original bytes
        # when no regions merge.
        #
        # @param threshold [Float] maximum per-coordinate difference
        # @return [Array(String, Integer)] rebuilt store bytes and number
        #   of regions removed
        def simplify_regions(threshold: 0.0)
          threshold = threshold.to_f
          representatives = []
          region_map = []
          @regions.each do |region|
            match = representatives.index do |rep|
              self.class.regions_similar?(region, rep, threshold)
            end
            if match
              region_map << match
            else
              region_map << representatives.length
              representatives << region
            end
          end
          dropped = @regions.length - representatives.length
          return [@raw, 0] if dropped.zero?

          new_item_data = @item_data.map do |data|
            consolidate_regions(data, region_map)
          end
          bytes = self.class.build(representatives, new_item_data,
                                   axis_count: @axis_count)
          [bytes, dropped]
        end

        # True when two regions differ by at most +threshold+ on every
        # coordinate (normalized F2DOT14 units).
        #
        # @param left [Array<Array<Integer>>]
        # @param right [Array<Array<Integer>>]
        # @param threshold [Float]
        # @return [Boolean]
        def self.regions_similar?(left, right, threshold)
          return false unless left.length == right.length

          left.each_with_index.all? do |(start, peak, finish), index|
            rstart, rpeak, rfinish = right[index]
            ((start - rstart).abs / 16384.0) <= threshold &&
              ((peak - rpeak).abs / 16384.0) <= threshold &&
              ((finish - rfinish).abs / 16384.0) <= threshold
          end
        end

        # Build ItemVariationStore bytes.
        #
        # @param regions [Array<Array<Array<Integer>>>] raw axis triples
        # @param item_data [Array<ItemData>]
        # @param axis_count [Integer, nil] defaults to region axis count
        # @return [String]
        def self.build(regions, item_data, axis_count: nil)
          axis_count ||= regions.first&.length || 0
          region_bytes = +"".b
          region_bytes << [axis_count, regions.length].pack("nn")
          regions.each do |region|
            region.each { |start, peak, finish| region_bytes << [start, peak, finish].pack("s>*") }
          end

          data_bytes = item_data.map(&:to_binary)
          header_size = 8 + (data_bytes.length * 4)
          region_list_offset = header_size
          pos = region_list_offset + region_bytes.bytesize
          offsets = data_bytes.map do |bytes|
            offset = pos
            pos += bytes.bytesize
            offset
          end

          io = +"".b
          io << [1, region_list_offset, data_bytes.length].pack("nNn")
          io << offsets.pack("N*") if offsets.any?
          io << region_bytes
          data_bytes.each { |bytes| io << bytes }
          io
        end

        # Return the absolute offset of an ItemVariationData decoded entry
        # (helper for tests / inspection).
        #
        # @param vsindex [Integer]
        # @return [ItemData, nil]
        def item_data_for(vsindex)
          @item_data[vsindex]
        end

        private

        def consolidate_regions(data, region_map)
          order = []
          groups = {}
          data.region_indices.each_with_index do |region_index, position|
            new_index = region_map[region_index]
            unless groups.key?(new_index)
              groups[new_index] = []
              order << new_index
            end
            groups[new_index] << position
          end

          rows = data.delta_rows.map do |row|
            order.map do |new_index|
              groups[new_index].reduce(0) { |sum, pos| sum + (row[pos] || 0) }
            end
          end
          max_abs = rows.flatten.map(&:abs).max || 0
          long_words = max_abs > 32_767
          if long_words && max_abs > 2_147_483_647
            raise SubsettingError, "Merged variation delta exceeds int32 range"
          end

          word_delta_count = (long_words ? LONG_WORDS : 0) | order.length
          ItemData.new(data.item_count, word_delta_count, order, rows)
        end
      end
    end
  end
end
