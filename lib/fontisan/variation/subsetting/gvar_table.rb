# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Reader, glyph filter and axis-pruning writer for the gvar table.
      #
      # gvar stores per-glyph tuple variations whose headers reference
      # either embedded peak tuples or a shared tuple array. Filtering to a
      # subset of glyphs rebuilds the glyph offset array; axis pruning
      # projects tuple vectors onto the retained axes and drops tuples that
      # vary only along removed axes.
      class GvarTable
        HEADER_SIZE = 20
        LONG_OFFSETS = 0x0001
        SHARED_POINT_NUMBERS = 0x8000
        TUPLE_COUNT_MASK = 0x0FFF
        RESERVED_COUNT_BITS = 0x7000

        # @return [String] raw gvar table bytes
        attr_reader :raw

        # @return [Integer]
        attr_reader :major_version, :minor_version, :axis_count,
                    :shared_tuple_count, :shared_tuples_offset,
                    :glyph_count, :flags, :glyph_variation_data_offset

        # @param raw [String] raw gvar table bytes
        def initialize(raw)
          @raw = raw.to_s.b
          if @raw.bytesize < HEADER_SIZE
            raise CorruptedVariationDataError.new(
              table: "gvar", details: "table shorter than header",
            )
          end

          @major_version, @minor_version, @axis_count, @shared_tuple_count,
            @shared_tuples_offset, @glyph_count, @flags,
            @glyph_variation_data_offset =
            @raw.byteslice(0, HEADER_SIZE).unpack("nnnnNnnN")
        end

        # @return [Boolean] true when glyph offsets are 32-bit
        def long_offsets?
          (@flags & LONG_OFFSETS) != 0
        end

        # Parsed shared tuple peak vectors (raw F2DOT14 integers).
        #
        # @return [Array<Array<Integer>>]
        def shared_tuples
          @shared_tuples ||= if @shared_tuple_count.zero?
                               []
                             else
                               bytes = @shared_tuple_count * @axis_count * 2
                               if @shared_tuples_offset + bytes > @raw.bytesize
                                 raise CorruptedVariationDataError.new(
                                   table: "gvar", details: "shared tuples run past the table",
                                 )
                               end

                               values = @raw.byteslice(@shared_tuples_offset, bytes).to_s.unpack("s>*")
                               values.each_slice(@axis_count).to_a
                             end
        end

        # Parsed per-glyph offsets (source glyph order).
        #
        # @return [Array<Integer>] offsets relative to the glyph data array
        def glyph_offsets
          @glyph_offsets ||= begin
            entry_size = long_offsets? ? 4 : 2
            count = @glyph_count + 1
            offset_bytes = @raw.byteslice(HEADER_SIZE, count * entry_size)
            if offset_bytes.nil? || offset_bytes.bytesize < count * entry_size
              raise CorruptedVariationDataError.new(
                table: "gvar", details: "glyph offsets truncated",
              )
            end

            values = if long_offsets?
                       offset_bytes.unpack("N*")
                     else
                       offset_bytes.unpack("n*").map { |v| v * 2 }
                     end
            if values.each_cons(2).any? { |a, b| b < a }
              raise CorruptedVariationDataError.new(
                table: "gvar", details: "glyph offsets decrease",
              )
            end
            if @glyph_variation_data_offset + values.last > @raw.bytesize
              raise CorruptedVariationDataError.new(
                table: "gvar", details: "glyph variation data runs past the table",
              )
            end

            values
          end
        end

        # Subset gvar to the glyphs in +glyph_order+.
        #
        # @param glyph_order [GlyphOrder]
        # @param axis_selection [AxisSelection, nil] defaults to identity
        # @return [String] rebuilt gvar bytes
        def subset(glyph_order, axis_selection: nil)
          selection = axis_selection || identity_selection
          unless selection.old_axis_count == @axis_count
            raise CorruptedVariationDataError.new(
              table: "gvar",
              details: "gvar axis count #{@axis_count} does not match " \
                       "fvar axis count #{selection.old_axis_count}",
            )
          end

          new_axis_count = selection.new_axis_count
          if selection.identity?
            new_shared = shared_tuples
            blocks = build_blocks(glyph_order) do |old_gid|
              source_glyph_data(old_gid)
            end
          else
            old_shared = shared_tuples
            new_shared, shared_remap = project_shared_tuples(old_shared, selection)
            blocks = build_blocks(glyph_order) do |old_gid|
              transform_glyph_block(source_glyph_data(old_gid), selection,
                                    old_shared, shared_remap)
            end
          end

          assemble(new_axis_count, new_shared, blocks, glyph_order.size)
        end

        # @return [String] raw glyph variation data for +glyph_id+
        def source_glyph_data(glyph_id)
          offsets = glyph_offsets
          if glyph_id.negative? || glyph_id >= @glyph_count
            raise SubsettingError, "Glyph ID #{glyph_id} out of range for gvar"
          end

          start_offset = offsets[glyph_id]
          end_offset = offsets[glyph_id + 1]
          return "".b if end_offset <= start_offset

          @raw.byteslice(@glyph_variation_data_offset + start_offset,
                         end_offset - start_offset).to_s
        end

        private

        def identity_selection
          AxisSelection.new(
            Array.new(@axis_count) { |i| "axis#{i}" },
            (0...@axis_count).to_a,
          )
        end

        def project_shared_tuples(shared, selection)
          remap = []
          projected = []
          shared.each do |tuple|
            new_tuple = selection.project_peak(tuple)
            if new_tuple.nil?
              remap << nil
            else
              remap << projected.length
              projected << new_tuple
            end
          end
          [projected, remap]
        end

        def build_blocks(glyph_order)
          glyph_order.old_gids.map do |old_gid|
            block = old_gid.nil? ? "".b : yield(old_gid)
            block = block.to_s.b
            # Short gvar offsets are stored divided by two, so every block
            # boundary must be even. Trailing zero padding is ignored.
            block << "\0".b if block.bytesize.odd?
            block
          end
        end

        def transform_glyph_block(block, selection, old_shared, shared_remap)
          return block if block.bytesize < 4

          count_field, data_offset = block.byteslice(0, 4).unpack("nn")
          tuple_count = count_field & TUPLE_COUNT_MASK
          return block if tuple_count.zero?

          has_shared_points = (count_field & SHARED_POINT_NUMBERS) != 0
          headers = []
          pos = 4
          tuple_count.times do
            header, pos = TupleVariationHeader.read(block, pos, @axis_count)
            headers << header
          end

          if data_offset < pos || data_offset > block.bytesize
            raise CorruptedVariationDataError.new(
              table: "gvar", details: "invalid glyph variation data offset",
            )
          end

          dpos = data_offset
          shared_points_raw = nil
          if has_shared_points
            shared_points_raw, dpos = TupleVariationHeader.read_packed_points(block, dpos)
          end
          headers.each do |header|
            tuple_end = dpos + header.variation_data_size
            if tuple_end > block.bytesize
              raise CorruptedVariationDataError.new(
                table: "gvar", details: "tuple variation data truncated",
              )
            end

            header.data = block.byteslice(dpos, header.variation_data_size)
            dpos = tuple_end
          end

          kept = headers.filter_map do |header|
            header.project(selection, shared_remap, old_shared)
          end
          return "".b if kept.empty?

          header_bytes = kept.map(&:to_binary).join
          new_data_offset = 4 + header_bytes.bytesize
          out = +"".b
          count_out = kept.length |
            (has_shared_points ? SHARED_POINT_NUMBERS : 0) |
            (count_field & RESERVED_COUNT_BITS)
          out << [count_out, new_data_offset].pack("nn")
          out << header_bytes
          out << (shared_points_raw || "".b)
          kept.each { |header| out << header.data.to_s }
          out
        end

        def assemble(axis_count, shared_tuples, blocks, glyph_count)
          max_offset = blocks.sum(&:bytesize)
          use_long = max_offset > (0xFFFF * 2)
          use_long ? 4 : 2
          offsets = [0]
          blocks.each { |block| offsets << (offsets.last + block.bytesize) }
          offset_bytes = if use_long
                           offsets.pack("N*")
                         else
                           offsets.map { |o| o / 2 }.pack("n*")
                         end

          shared_bytes = shared_tuples.map { |tuple| tuple.pack("s>*") }.join
          shared_offset = shared_tuples.empty? ? 0 : HEADER_SIZE + offset_bytes.bytesize
          glyph_data_offset = HEADER_SIZE + offset_bytes.bytesize + shared_bytes.bytesize
          new_flags = (@flags & ~LONG_OFFSETS) | (use_long ? LONG_OFFSETS : 0)

          io = +"".b
          io << [
            @major_version, @minor_version, axis_count, shared_tuples.length,
            shared_offset, glyph_count, new_flags, glyph_data_offset
          ].pack("nnnnNnnN")
          io << offset_bytes
          io << shared_bytes
          blocks.each { |block| io << block }
          io
        end
      end
    end
  end
end
