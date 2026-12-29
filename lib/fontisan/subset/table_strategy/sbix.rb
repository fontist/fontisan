# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # sbix strategy: rebuilds every bitmap strike so its glyphDataOffsets
      # array covers only the subset's glyph IDs. Glyph records are copied
      # verbatim except "dupe" records, whose referenced glyph ID is
      # remapped (dupe targets are added to the glyph closure).
      class Sbix
        TAG = "sbix"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          num_src_glyphs = RawBytes.num_glyphs(context.font)
          data = RawBytes.fetch(context, TAG, table)
          parsed = parse(data, num_src_glyphs, TAG, validate_dupe_target: true)
          mapping = context.mapping
          new_count = mapping.size

          strikes = parsed[:strikes].map do |strike|
            source_glyphs = strike[:glyphs]
            records = []
            offsets = []
            header_size = 4 + ((new_count + 1) * 4)
            running = header_size
            offsets << running
            new_count.times do |new_gid|
              old_gid = mapping.old_id(new_gid)
              record = old_gid ? source_glyphs[old_gid] : nil
              if record
                record = remap_dupe(record, mapping)
                bytes = record[:bytes]
                records << bytes
                running += bytes.bytesize
              end
              offsets << running
            end
            out = String.new(encoding: Encoding::BINARY)
            out << [strike[:ppem], strike[:ppi]].pack("nn")
            offsets.each { |off| out << [off].pack("N") }
            records.each { |r| out << r }
            out
          end

          header_size = 8 + (parsed[:num_strikes] * 4)
          out = String.new(encoding: Encoding::BINARY)
          out << [1, 0, parsed[:num_strikes]].pack("nnN")
          pos = header_size
          offsets = strikes.map do |strike|
            at = pos
            pos += strike.bytesize
            at
          end
          out << offsets.pack("N*")
          out << strikes.join
          out
        end

        # Expand +glyphs+ with the targets of "dupe" records used by the
        # retained glyphs.
        def self.closure_glyphs(raw, glyphs, num_glyphs)
          parsed = parse(raw, num_glyphs, TAG, validate_dupe_target: true)
          queue = glyphs.keys.dup
          until queue.empty?
            gid = queue.shift
            parsed[:strikes].each do |strike|
              record = strike[:glyphs][gid]
              next unless record && record[:dupe]

              target = record[:dupe]
              next if glyphs[target]

              glyphs[target] = true
              queue << target
            end
          end
        end

        def self.validate(data, num_glyphs:, tag: TAG)
          parsed = parse(data, num_glyphs, tag, validate_dupe_target: true)
          parsed[:strikes].each do |strike|
            strike[:glyphs].each do |record|
              next unless record && record[:dupe]
              next if record[:dupe] < num_glyphs

              RawBytes.fail!(tag, "dupe record references glyph #{record[:dupe]} >= numGlyphs")
            end
          end
        end

        class << self
          private

          def remap_dupe(record, mapping)
            return record unless record[:dupe]

            new_target = mapping.new_id(record[:dupe])
            unless new_target
              RawBytes.fail!(TAG, "dupe record references glyph #{record[:dupe]} not in subset")
            end

            remapped = record[:bytes].dup
            remapped[8, 2] = [new_target].pack("n")
            { bytes: remapped, dupe: new_target }
          end

          def parse(data, num_glyphs, tag, validate_dupe_target:)
            RawBytes.fail!(tag, "table too short") if data.bytesize < 8
            version = RawBytes.u16(data, 0, tag)
            RawBytes.fail!(tag, "unsupported sbix version #{version}") unless version == 1

            num_strikes = RawBytes.u32(data, 4, tag)
            if 8 + (num_strikes * 4) > data.bytesize
              RawBytes.fail!(tag, "strike offset array runs past table")
            end

            offsets = Array.new(num_strikes) { |i| RawBytes.u32(data, 8 + (i * 4), tag) }
            strikes = []
            offsets.each_with_index do |strike_off, index|
              strike_end = index + 1 < num_strikes ? offsets[index + 1] : data.bytesize
              if strike_off < 8 + (num_strikes * 4) || strike_end < strike_off ||
                  strike_end > data.bytesize
                RawBytes.fail!(tag, "invalid strike offset")
              end
              strikes << parse_strike(data, strike_off, strike_end, num_glyphs, tag,
                                      validate_dupe_target: validate_dupe_target)
            end
            { num_strikes: num_strikes, strikes: strikes }
          end

          def parse_strike(data, strike_off, strike_end, num_glyphs, tag,
                           validate_dupe_target:)
            size = strike_end - strike_off
            header_size = 4 + ((num_glyphs + 1) * 4)
            RawBytes.fail!(tag, "strike too short") if size < header_size

            ppem = RawBytes.u16(data, strike_off, tag)
            ppi = RawBytes.u16(data, strike_off + 2, tag)
            glyph_offsets = Array.new(num_glyphs + 1) do |i|
              RawBytes.u32(data, strike_off + 4 + (i * 4), tag)
            end
            glyph_offsets.each_cons(2) do |prev, curr|
              RawBytes.fail!(tag, "glyph offsets not ascending") if curr < prev
            end
            if glyph_offsets.first < header_size || glyph_offsets.last > size
              RawBytes.fail!(tag, "glyph data offsets outside strike")
            end

            glyphs = Array.new(num_glyphs) do |gid|
              start_off = glyph_offsets[gid]
              end_off = glyph_offsets[gid + 1]
              next nil if end_off == start_off

              length = end_off - start_off
              RawBytes.fail!(tag, "glyph record too short") if length < 8
              abs = strike_off + start_off
              bytes = data.byteslice(abs, length)
              gtype = bytes.byteslice(4, 4)
              if gtype == "dupe"
                RawBytes.fail!(tag, "dupe record must be 10 bytes") unless length == 10
                target = bytes.byteslice(8, 2).unpack1("n")
                if validate_dupe_target && target >= num_glyphs
                  RawBytes.fail!(tag, "dupe target #{target} >= numGlyphs")
                end

                { bytes: bytes, dupe: target }
              else
                { bytes: bytes, dupe: nil }
              end
            end
            { ppem: ppem, ppi: ppi, glyphs: glyphs }
          end
        end
      end
    end
  end
end
