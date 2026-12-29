# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # Kern strategy: filters Format 0 kerning pairs to the subset and
      # remaps both glyph IDs. Both the Windows/OpenType version 0 layout
      # (uint16 fields) and Apple version 1.0 (uint32 fields) are handled.
      # Any other subtable format fails closed with SubsettingError.
      class Kern
        TAG = "kern"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          subtables = parse_subtables(data, TAG)
          rebuilt = []

          subtables.each do |subtable|
            pairs = remap_pairs(subtable[:pairs], context.mapping)
            next if pairs.empty?

            rebuilt << encode_subtable(subtable, pairs)
          end
          return nil if rebuilt.empty?

          header = if subtables.first[:kind] == :apple
                     [0x00010000, rebuilt.size].pack("NN")
                   else
                     [0, rebuilt.size].pack("nn")
                   end
          header + rebuilt.join
        end

        # Validate assembled kern bytes: only Format 0 subtables, pairs
        # sorted, glyph IDs in range.
        def self.validate(data, num_glyphs:, tag: TAG)
          subtables = parse_subtables(data, tag)
          subtables.each do |subtable|
            prev = nil
            subtable[:pairs].each do |left, right, _value|
              RawBytes.fail!(tag, "pair glyph #{left} >= numGlyphs") if left >= num_glyphs
              RawBytes.fail!(tag, "pair glyph #{right} >= numGlyphs") if right >= num_glyphs
              if prev && ([left, right] <=> prev) <= 0
                RawBytes.fail!(tag, "kerning pairs are not strictly sorted")
              end

              prev = [left, right]
            end
          end
        end

        class << self
          private

          def parse_subtables(data, tag)
            RawBytes.fail!(tag, "table too short") if data.bytesize < 4
            first = data.byteslice(0, 4).unpack1("N")
            if first == 0x00010000
              parse_apple(data, tag)
            else
              parse_ms(data, tag)
            end
          end

          def parse_ms(data, tag)
            RawBytes.fail!(tag, "table too short") if data.bytesize < 4
            version = RawBytes.u16(data, 0, tag)
            RawBytes.fail!(tag, "unsupported kern version #{version}") unless version.zero?

            count = RawBytes.u16(data, 2, tag)
            pos = 4
            Array.new(count) do
              sub_start = pos
              sub_version = RawBytes.u16(data, pos, tag)
              length = RawBytes.u16(data, pos + 2, tag)
              coverage = RawBytes.u16(data, pos + 4, tag)
              RawBytes.fail!(tag, "unsupported kern subtable version #{sub_version}") unless sub_version.zero?
              RawBytes.fail!(tag, "subtable length #{length} too short") if length < 14
              RawBytes.fail!(tag, "subtable runs past table") if sub_start + length > data.bytesize

              format = coverage >> 8
              RawBytes.fail!(tag, "unsupported kern subtable format #{format}") unless format.zero?

              body_start = pos + 6
              body_len = length - 6
              pairs = parse_format0_pairs(data, body_start, body_len, tag)
              pos = sub_start + length
              { kind: :ms, header: [0, 0, coverage], pairs: pairs,
                length_field: length, body_start: body_start, sub_start: sub_start }
            end
          end

          def parse_apple(data, tag)
            count = RawBytes.u32(data, 4, tag)
            pos = 8
            Array.new(count) do
              sub_start = pos
              length = RawBytes.u32(data, pos, tag)
              coverage = RawBytes.u16(data, pos + 4, tag)
              tuple_index = RawBytes.u16(data, pos + 6, tag)
              RawBytes.fail!(tag, "subtable length #{length} too short") if length < 16
              RawBytes.fail!(tag, "subtable runs past table") if sub_start + length > data.bytesize

              format = coverage & 0xFF
              RawBytes.fail!(tag, "unsupported kern subtable format #{format}") unless format.zero?

              body_start = pos + 8
              body_len = length - 8
              pairs = parse_format0_pairs(data, body_start, body_len, tag)
              pos = sub_start + length
              { kind: :apple, header: [length, coverage, tuple_index],
                pairs: pairs, length_field: length, body_start: body_start,
                sub_start: sub_start }
            end
          end

          def parse_format0_pairs(data, body_start, body_len, tag)
            RawBytes.fail!(tag, "format 0 body too short") if body_len < 8
            n_pairs = RawBytes.u16(data, body_start, tag)
            RawBytes.fail!(tag, "pair array runs past subtable") if 8 + (n_pairs * 6) > body_len

            Array.new(n_pairs) do |i|
              off = body_start + 8 + (i * 6)
              [RawBytes.u16(data, off, tag), RawBytes.u16(data, off + 2, tag),
               RawBytes.i16(data, off + 4, tag)]
            end
          end

          def remap_pairs(pairs, mapping)
            out = []
            pairs.each do |left, right, value|
              nl = mapping.new_id(left)
              nr = mapping.new_id(right)
              out << [nl, nr, value] if nl && nr
            end
            out.sort_by { |left, right, _| [left, right] }
          end

          def encode_subtable(subtable, pairs)
            body = String.new(encoding: Encoding::BINARY)
            n = pairs.size
            search_range = n.zero? ? 0 : 6 * (1 << Math.log2(n).floor)
            entry_selector = n.zero? ? 0 : Math.log2(n).floor
            range_shift = (n * 6) - search_range
            body << [n, search_range, entry_selector, range_shift].pack("n4")
            pairs.each do |left, right, value|
              body << [left, right].pack("nn") << [value].pack("s>")
            end

            if subtable[:kind] == :apple
              length = 8 + body.bytesize
              [length, subtable[:header][1], subtable[:header][2]].pack("Nnn") + body
            else
              length = 6 + body.bytesize
              [subtable[:header][0], length, subtable[:header][2]].pack("nnn") + body
            end
          end
        end
      end
    end
  end
end
