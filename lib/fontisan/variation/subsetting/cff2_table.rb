# frozen_string_literal: true

require "stringio"

module Fontisan
  module Variation
    module Subsetting
      # Reader, glyph filter and axis-pruning writer for the CFF2 table.
      #
      # Layout of the rebuilt table:
      #
      #   Header (5 bytes)
      #   Top DICT               (offsets patched to new positions)
      #   Global Subr INDEX      (glyph/axis filtered)
      #   [Variable Store]       (regions pruned on axis subsetting)
      #   [FDArray INDEX]        (Private offsets patched)
      #   [Private DICTs + Local Subrs] (blends rewritten on axis subsetting)
      #   [FDSelect]             (filtered to subset glyphs)
      #   CharStrings INDEX      (filtered to subset glyphs)
      #
      # Glyph subsetting filters CharStrings and FDSelect; axis pruning
      # rebuilds the ItemVariationStore regions and removes the dropped
      # delta operands from every blend in CharStrings, subroutines and
      # Private DICTs so the remaining variation evaluates identically on
      # the retained design space.
      class Cff2Table
        OP_CHARSTRINGS = 17
        OP_VSTORE = 24
        OP_FDARRAY = [12, 36].freeze
        OP_FDSELECT = [12, 37].freeze
        OP_PRIVATE = 18
        OP_SUBRS = 19
        MAX_TOPDICT_ITERATIONS = 16

        # @return [String] raw CFF2 bytes
        attr_reader :raw

        # @param raw [String] raw CFF2 table bytes
        def initialize(raw)
          @raw = raw.to_s.b
          @reader = Tables::Cff2::TableReader.new(@raw)
          @header = @reader.read_header
          @top_dict = @reader.read_top_dict
          @charstrings_offset = @top_dict[OP_CHARSTRINGS]
          @charstrings = read_index(@charstrings_offset)
          @gsubr_offset = @header[:header_size] + @header[:top_dict_length]
          @gsubr = read_index(@gsubr_offset)
          @fdarray_offset = @top_dict[OP_FDARRAY]
          @fdarray = @fdarray_offset ? read_index(@fdarray_offset) : nil
          @fdselect_offset = @top_dict[OP_FDSELECT]
          @vstore_offset = @top_dict[OP_VSTORE]
          @fd_select = if @fdselect_offset && @charstrings
                         Tables::Cff2::FdSelect.read(
                           @raw, @fdselect_offset, @charstrings.count
                         )
                       end
        rescue Fontisan::Error
          raise
        rescue StandardError => e
          raise CorruptedVariationDataError.new(
            table: "CFF2", details: e.message,
          )
        end

        # Rebuild the CFF2 table.
        #
        # @param glyph_order [GlyphOrder, nil] nil keeps every source glyph
        # @param axis_selection [AxisSelection, nil] nil/identity keeps all axes
        # @return [String] rebuilt CFF2 bytes
        def subset(glyph_order: nil, axis_selection: nil)
          return @raw unless @charstrings

          identity_order = glyph_order.nil? ||
            glyph_order.identity_cover?(@charstrings.count)
          identity_axes = axis_selection.nil? || axis_selection.identity?
          return @raw if identity_order && identity_axes

          entries = parse_source_fd_entries
          charstrings = @charstrings.to_a
          global_subrs = @gsubr ? @gsubr.to_a : []
          vstore_bytes = source_vstore_bytes

          unless identity_axes
            result = rewrite_for_axes(axis_selection, entries, charstrings, global_subrs)
            charstrings = result[:charstrings]
            global_subrs = result[:global_subrs]
            entries = result[:fd_entries]
            vstore_bytes = result[:vstore_bytes]
          end

          fdselect_bytes = build_fdselect(glyph_order)
          charstrings = filter_charstrings(charstrings, glyph_order)

          build_table(charstrings, global_subrs, entries, fdselect_bytes,
                      vstore_bytes)
        end

        # Merge ItemVariationStore regions that match within +threshold+
        # and rewrite blends so merged delta operands are summed.
        #
        # @param threshold [Float] normalized F2DOT14 coordinate tolerance
        # @return [Array(String, Integer)] rebuilt CFF2 bytes and the number
        #   of regions removed (raw bytes and 0 when nothing merges)
        def simplify_regions(threshold: 0.0)
          return [@raw, 0] unless @vstore_offset && @charstrings

          vstore = source_vstore_bytes
          length = read_u16(vstore, 0)
          store = ItemVariationStore.parse(vstore.byteslice(2, length))
          representatives = []
          region_map = []
          store.regions.each do |region|
            match = representatives.index do |rep|
              ItemVariationStore.regions_similar?(region, rep, threshold.to_f)
            end
            if match
              region_map << match
            else
              region_map << representatives.length
              representatives << region
            end
          end
          dropped = store.regions.length - representatives.length
          return [@raw, 0] if dropped.zero?

          plans = []
          new_item_data = store.item_data.map do |data|
            groups, indices, rows, word_delta_count =
              merge_region_data(data, region_map)
            plans << { old_count: data.region_indices.length, groups: groups }
            ItemVariationStore::ItemData.new(
              data.item_count, word_delta_count, indices, rows
            )
          end
          new_store = ItemVariationStore.build(
            representatives, new_item_data, axis_count: store.axis_count
          )
          if new_store.bytesize > 0xFFFF
            raise SubsettingError,
                  "CFF2 VarStore exceeds the 16-bit length field after simplification"
          end

          entries = parse_source_fd_entries
          rewriter = Cff2BlendRewriter.new(
            region_plans: plans,
            charstrings: @charstrings.to_a,
            fd_select: @fd_select,
            global_subrs: @gsubr ? @gsubr.to_a : [],
            local_subrs: entries.map { |entry| entry[:subrs_data] || [] },
            private_dicts: entries.map { |entry| entry[:priv_bytes] },
          )
          result = rewriter.rewrite
          updated_entries = rebuild_entries(entries, result)
          bytes = build_table(
            result.charstrings, result.global_subrs, updated_entries,
            build_fdselect(nil),
            [new_store.bytesize].pack("n") + new_store
          )
          [bytes, dropped]
        end

        private

        def merge_region_data(data, region_map)
          positions = {}
          order = []
          data.region_indices.each_with_index do |region_index, position|
            new_index = region_map[region_index]
            unless positions.key?(new_index)
              positions[new_index] = []
              order << new_index
            end
            positions[new_index] << position
          end
          groups = order.map { |new_index| positions[new_index] }
          rows = data.delta_rows.map do |row|
            groups.map do |sources|
              sources.sum { |position| row[position] || 0 }
            end
          end
          max_abs = rows.flatten.map(&:abs).max || 0
          long_words = max_abs > 32_767
          if long_words && max_abs > 2_147_483_647
            raise SubsettingError, "Merged CFF2 delta exceeds int32 range"
          end

          word_delta_count =
            (long_words ? ItemVariationStore::LONG_WORDS : 0) | groups.length
          [groups, order, rows, word_delta_count]
        end

        # ---- source parsing ----------------------------------------------

        def read_index(offset)
          return nil unless offset

          Tables::Cff2::Index.read(@raw, offset)
        end

        def source_vstore_bytes
          return nil unless @vstore_offset

          read_u16(@raw, @vstore_offset).then do |length|
            if length.nil?
              raise CorruptedVariationDataError.new(
                table: "CFF2", details: "VarStore length truncated",
              )
            end

            bytes = @raw.byteslice(@vstore_offset, 2 + length)
            if bytes.nil? || bytes.bytesize < 2 + length
              raise CorruptedVariationDataError.new(
                table: "CFF2", details: "VarStore runs past the table",
              )
            end

            bytes
          end
        end

        def parse_source_fd_entries
          return [] unless @fdarray

          @fdarray.to_a.map do |fd_bytes|
            parsed = @reader.parse_dict(fd_bytes)
            priv = parsed[OP_PRIVATE]
            entry = { parsed: parsed, priv_size: nil, priv_bytes: nil,
                      subrs_rel: nil, subrs_data: [], priv_blob: nil }
            next entry unless priv.is_a?(Array) && priv.size == 2

            size, offset = priv
            priv_bytes = @raw.byteslice(offset, size).to_s
            entry[:priv_size] = size
            entry[:priv_bytes] = priv_bytes
            subrs_rel = private_subrs_offset(priv_bytes)
            if subrs_rel
              if subrs_rel < priv_bytes.bytesize
                raise SubsettingError,
                      "CFF2 Private DICT Subrs offset overlaps the Private DICT"
              end

              subrs_abs = offset + subrs_rel
              index = read_index(subrs_abs)
              if index
                entry[:subrs_rel] = subrs_rel
                entry[:subrs_data] = index.to_a
                entry[:priv_blob] = priv_bytes +
                  ("\0".b * (subrs_rel - priv_bytes.bytesize)) +
                  @raw.byteslice(subrs_abs, index.total_size).to_s
              end
            end
            entry[:priv_blob] ||= priv_bytes
            entry
          end
        end

        def private_subrs_offset(priv_bytes)
          dict = @reader.parse_dict(priv_bytes)
          value = dict[OP_SUBRS]
          value.is_a?(Integer) ? value : nil
        end

        # ---- axis pruning -------------------------------------------------

        def rewrite_for_axes(selection, entries, charstrings, global_subrs)
          plans, pruned_vstore = prune_vstore(selection)
          local_subrs = entries.map { |entry| entry[:subrs_data] || [] }
          private_dicts = entries.map { |entry| entry[:priv_bytes] }
          rewriter = Cff2BlendRewriter.new(
            region_plans: plans,
            charstrings: charstrings,
            fd_select: @fd_select,
            global_subrs: global_subrs,
            local_subrs: local_subrs,
            private_dicts: private_dicts,
          )
          result = rewriter.rewrite
          {
            charstrings: result.charstrings,
            global_subrs: result.global_subrs,
            fd_entries: rebuild_entries(entries, result),
            vstore_bytes: pruned_vstore,
          }
        end

        def rebuild_entries(entries, result)
          entries.each_with_index.map do |entry, fd_index|
            updated = entry.dup
            rewritten_priv = result.private_dicts[fd_index]
            if rewritten_priv
              updated[:priv_bytes] = rewritten_priv
              updated[:priv_size] = rewritten_priv.bytesize
            end
            subrs_data = result.local_subrs[fd_index] || []
            updated[:subrs_data] = subrs_data
            updated[:priv_blob] = build_private_blob(updated, subrs_data)
            updated
          end
        end

        # Build region plans (old region count + kept positions per
        # ItemVariationData) and the pruned VarStore bytes.
        def prune_vstore(selection)
          return [[], nil] unless @vstore_offset

          vstore = source_vstore_bytes
          length = read_u16(vstore, 0)
          store = ItemVariationStore.parse(vstore.byteslice(2, length))
          region_map = []
          new_regions = []
          store.regions.each do |region|
            projected = selection.project_region(region)
            if projected.nil?
              region_map << nil
            else
              region_map << new_regions.length
              new_regions << projected
            end
          end
          plans = store.item_data.map do |data|
            keep = []
            data.region_indices.each_with_index do |region_index, pos|
              keep << pos unless region_map[region_index].nil?
            end
            { old_count: data.region_indices.length, keep: keep }
          end
          new_item_data = store.item_data.map { |data| data.prune_regions(region_map) }
          pruned = ItemVariationStore.build(new_regions, new_item_data,
                                            axis_count: selection.new_axis_count)
          if pruned.bytesize > 0xFFFF
            raise SubsettingError,
                  "CFF2 VarStore exceeds the 16-bit length field after pruning"
          end

          [plans, [pruned.bytesize].pack("n") + pruned]
        end

        def build_private_blob(entry, subrs_data)
          priv_bytes = entry[:priv_bytes] || "".b
          return priv_bytes unless entry[:subrs_rel] && subrs_data

          subrs_rel = entry[:subrs_rel]
          if priv_bytes.bytesize > subrs_rel
            raise SubsettingError,
                  "Rewritten CFF2 Private DICT exceeds the Subrs offset"
          end

          subrs_index = Tables::Cff2::IndexBuilder.build(subrs_data)
          entry[:priv_size] = priv_bytes.bytesize
          priv_bytes + ("\0".b * (subrs_rel - priv_bytes.bytesize)) +
            subrs_index
        end

        # ---- glyph filtering ----------------------------------------------

        def build_fdselect(glyph_order)
          return nil unless @fd_select

          assignments = if glyph_order
                          glyph_order.old_gids.map do |old_gid|
                            old_gid.nil? ? 0 : (@fd_select[old_gid] || 0)
                          end
                        else
                          @fd_select
                        end
          Tables::Cff2::FdSelect.build(assignments)
        end

        def filter_charstrings(charstrings, glyph_order)
          return charstrings unless glyph_order

          glyph_order.old_gids.map do |old_gid|
            old_gid.nil? ? "".b : (charstrings[old_gid] || "".b)
          end
        end

        # ---- layout / serialization --------------------------------------

        def build_table(charstrings, global_subrs, entries, fdselect_bytes,
                        vstore_bytes)
          charstrings_bytes = Tables::Cff2::IndexBuilder.build(charstrings)
          gsubr_bytes = Tables::Cff2::IndexBuilder.build(global_subrs)
          filtered = {
            charstrings_bytes: charstrings_bytes,
            gsubr_bytes: gsubr_bytes,
            fdselect_bytes: fdselect_bytes,
            fdarray_entries: entries,
            vstore_bytes: vstore_bytes,
          }
          layout = converge_layout(filtered)
          write_table(layout, filtered)
        end

        def build_fdarray_bytes(entries, priv_offsets)
          rebuilt = entries.each_with_index.map do |entry, idx|
            parsed = entry[:parsed].dup
            if entry[:priv_size]
              parsed[OP_PRIVATE] = [entry[:priv_size], priv_offsets[idx] || 0]
            end
            encode_font_dict(parsed)
          end
          Tables::Cff2::IndexBuilder.build(rebuilt)
        end

        def converge_layout(filtered)
          top_dict_size = @header[:top_dict_length]
          placeholder_offsets = Array.new(filtered[:fdarray_entries].size, 0)
          fdarray_placeholder = if filtered[:fdarray_entries].any?
                                  build_fdarray_bytes(filtered[:fdarray_entries],
                                                      placeholder_offsets)
                                end
          priv_blobs = filtered[:fdarray_entries].map do |entry|
            entry[:priv_blob] || "".b
          end

          prev_size = nil
          layout = nil
          MAX_TOPDICT_ITERATIONS.times do
            layout = layout_offsets(filtered, top_dict_size, fdarray_placeholder,
                                    priv_blobs)
            top_dict_size = build_top_dict_bytes(layout).bytesize
            break if top_dict_size == prev_size

            prev_size = top_dict_size
          end

          finalize_layout(layout, top_dict_size, filtered, priv_blobs)
        end

        def layout_offsets(filtered, top_dict_size, fdarray_blobs, priv_blobs)
          pos = @header[:header_size] + top_dict_size
          layout = { top_dict_size: top_dict_size }

          layout[:gsubr_offset] = pos
          layout[:gsubr_bytes] = filtered[:gsubr_bytes]
          pos += layout[:gsubr_bytes].bytesize

          if filtered[:vstore_bytes]
            layout[:vstore_offset] = pos
            layout[:vstore_bytes] = filtered[:vstore_bytes]
            pos += layout[:vstore_bytes].bytesize
          end

          if fdarray_blobs
            layout[:fdarray_offset] = pos
            layout[:fdarray_bytes] = fdarray_blobs
            pos += fdarray_blobs.bytesize

            priv_offsets = priv_blobs.map do |blob|
              off = pos
              pos += blob.bytesize
              off
            end
            layout[:private_dict_offsets] = priv_offsets
            layout[:private_dicts] = priv_blobs
          end

          if filtered[:fdselect_bytes]
            layout[:fdselect_offset] = pos
            layout[:fdselect_bytes] = filtered[:fdselect_bytes]
            pos += layout[:fdselect_bytes].bytesize
          end

          layout[:charstrings_offset] = pos
          layout[:charstrings_bytes] = filtered[:charstrings_bytes]
          layout
        end

        def build_top_dict_bytes(layout)
          td = @top_dict.dup
          td[OP_CHARSTRINGS] = layout[:charstrings_offset]
          td[OP_VSTORE] = layout[:vstore_offset] if layout[:vstore_offset]
          td[OP_FDARRAY] = layout[:fdarray_offset] if layout[:fdarray_offset]
          td[OP_FDSELECT] = layout[:fdselect_offset] if layout[:fdselect_offset]
          encode_dict(td)
        end

        def finalize_layout(layout, top_dict_size, filtered, priv_blobs)
          final = layout.dup
          final[:top_dict_bytes] = build_top_dict_bytes(layout)
          final[:header_bytes] = Tables::Cff2::Header.build(
            top_dict_size: top_dict_size,
          )
          if filtered[:fdarray_entries].any?
            final[:fdarray_bytes] = build_fdarray_bytes(
              filtered[:fdarray_entries], final[:private_dict_offsets] || []
            )
          end
          final
        end

        def write_table(layout, _filtered)
          io = StringIO.new(+"".b)
          io << layout[:header_bytes]
          io << layout[:top_dict_bytes]
          io << layout[:gsubr_bytes]
          io << layout[:vstore_bytes] if layout[:vstore_bytes]
          io << layout[:fdarray_bytes] if layout[:fdarray_bytes]
          (layout[:private_dicts] || []).each { |pd| io << pd }
          io << layout[:fdselect_bytes] if layout[:fdselect_bytes]
          io << layout[:charstrings_bytes]
          io.string
        end

        # ---- binary helpers ------------------------------------------------

        def read_u16(data, offset)
          return nil if offset.negative? || offset + 2 > data.bytesize

          data.byteslice(offset, 2).unpack1("n")
        end

        def encode_dict(dict)
          io = +"".b
          dict.each do |operator, operands|
            Array(operands).each do |value|
              io << Tables::Cff2::DictEncoder.encode_integer(value.to_i)
            end
            io << Tables::Cff2::DictEncoder.encode_operator(operator)
          end
          io
        end

        def encode_font_dict(parsed)
          io = +"".b
          parsed.each do |operator, operands|
            values = Array(operands)
            if operator == OP_PRIVATE && values.size == 2
              io << encode_int32(values[0].to_i)
              io << encode_int32(values[1].to_i)
            else
              values.each do |value|
                io << Tables::Cff2::DictEncoder.encode_integer(value.to_i)
              end
            end
            io << Tables::Cff2::DictEncoder.encode_operator(operator)
          end
          io
        end

        def encode_int32(value)
          [29, value].pack("CN")
        end
      end
    end
  end
end
