# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Reader, glyph filter and axis-pruning writer for the HVAR and VVAR
      # metrics variation tables.
      #
      # Both tables share the same layout: a version header, an
      # ItemVariationStore offset, and per-metric DeltaSetIndexMap offsets.
      # HVAR has three maps (advance width, LSB, RSB); VVAR has four
      # (advance height, TSB, BSB, vertical origin).
      class MetricsTable
        TAGS = {
          "HVAR" => { map_count: 3, header_size: 20 },
          "VVAR" => { map_count: 4, header_size: 24 },
        }.freeze

        # @return [String] table tag ("HVAR" or "VVAR")
        attr_reader :tag

        # @return [String] raw table bytes
        attr_reader :raw

        # @return [Integer]
        attr_reader :major_version, :minor_version, :item_variation_store_offset

        # @return [Array<Integer>] map offsets, one per metric slot
        attr_reader :map_offsets

        # @param tag [String] "HVAR" or "VVAR"
        # @param raw [String] raw table bytes
        def initialize(tag, raw)
          @tag = tag
          @config = TAGS.fetch(tag) do
            raise ArgumentError, "Unsupported metrics variation table: #{tag}"
          end
          @raw = raw.to_s.b
          @header_size = @config[:header_size]
          @map_count = @config[:map_count]
          if @raw.bytesize < @header_size
            raise CorruptedVariationDataError.new(
              table: tag, details: "table shorter than header",
            )
          end

          @major_version, @minor_version, @item_variation_store_offset =
            @raw.byteslice(0, 8).unpack("nnN")
          @map_offsets = @raw.byteslice(8, @map_count * 4).unpack("N*")
        end

        # Subset the table for +glyph_order+ and/or prune its variation store.
        #
        # Glyph maps are projected onto the new glyph order and the
        # variation store keeps only the delta-set items those maps
        # reference, renumbering outer/inner indexes accordingly.
        #
        # @param glyph_order [GlyphOrder]
        # @param axis_selection [AxisSelection, nil] defaults to identity
        # @return [String] rebuilt HVAR/VVAR bytes
        def subset(glyph_order, axis_selection: nil)
          selection = axis_selection || identity_selection
          store = read_store
          if store && !selection.identity?
            store = ItemVariationStore.parse(store.prune_axes(selection))
          end

          slot_entries = project_slot_entries(glyph_order, store)
          maps, store_bytes = if store
                                build_item_pruned_maps(slot_entries, store)
                              else
                                [slot_entries.map { |e| e && DeltaSetIndexMap.build(e) },
                                 nil]
                              end
          rebuild(maps, store_bytes)
        end

        # Merge similar regions in the ItemVariationStore and rewrite the
        # table with the simplified store. Delta-set map indexes are
        # unchanged because item row order is preserved.
        #
        # @param threshold [Float] normalized F2DOT14 tolerance
        # @return [Array(String, Integer)] rebuilt table bytes and number
        #   of regions removed (raw bytes and 0 when nothing merges)
        def simplify_regions(threshold: 0.0)
          store = read_store
          return [@raw, 0] unless store

          new_store, dropped = store.simplify_regions(threshold: threshold)
          return [@raw, 0] if dropped.zero?

          maps = @map_offsets.map do |offset|
            next nil if offset.zero?

            DeltaSetIndexMap.build(DeltaSetIndexMap.read(@raw, offset).entries)
          end
          [rebuild(maps, new_store), dropped]
        end

        private

        def identity_selection
          store = read_store
          count = store ? store.axis_count : 0
          AxisSelection.new(
            Array.new(count) { |i| "axis#{i}" },
            (0...count).to_a,
          )
        end

        def read_store
          return nil if @item_variation_store_offset.zero?

          ItemVariationStore.parse(
            @raw.byteslice(@item_variation_store_offset..),
          )
        end

        # Per-slot delta-index entries for the new glyph order. Entries are
        # nil for NULL slots without an implicit mapping (non-advance maps).
        def project_slot_entries(glyph_order, store)
          @map_offsets.each_with_index.map do |offset, slot|
            if offset.zero?
              next nil unless slot.zero?

              if store || !glyph_order.identity?
                glyph_order.old_gids.map { |old| old.nil? ? nil : [0, old] }
              end
            else
              source = DeltaSetIndexMap.read(@raw, offset)
              source.project(glyph_order)
            end
          end
        end

        def build_item_pruned_maps(slot_entries, store)
          default_pair = first_valid_pair(store)
          fallback = default_pair || [0, 0]
          entries = slot_entries.map do |slot|
            next nil if slot.nil?

            slot.map do |pair|
              pair && valid_pair?(store, pair) ? pair : fallback
            end
          end

          used = entries.compact.flatten(1).uniq
          unless default_pair && !used.empty?
            return [entries.map { |slot| slot && DeltaSetIndexMap.build(slot) },
                    store.to_binary]
          end

          bytes, remap = store.prune_items(used)
          maps = entries.map do |slot|
            next nil if slot.nil?

            DeltaSetIndexMap.build(slot.map { |pair| remap.fetch(pair, pair) })
          end
          [maps, bytes]
        end

        def first_valid_pair(store)
          store.item_data.each_with_index do |data, outer|
            return [outer, 0] if data.item_count.positive?
          end
          nil
        end

        def valid_pair?(store, pair)
          outer, inner = pair
          data = store.item_data[outer]
          !data.nil? && inner < data.item_count
        end

        def rebuild(maps, store_bytes)
          new_offsets = []
          body = +"".b
          pos = @header_size
          maps.each do |bytes|
            if bytes
              new_offsets << pos
              body << bytes
              pos += bytes.bytesize
            else
              new_offsets << 0
            end
          end

          if store_bytes
            store_offset = pos
            body << store_bytes
          else
            store_offset = 0
          end

          io = +"".b
          io << [@major_version, @minor_version, store_offset].pack("nnN")
          io << new_offsets.pack("N*")
          io << body
          io
        end
      end
    end
  end
end
