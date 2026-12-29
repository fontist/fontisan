# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # SVG ("SVG ") strategy: filters glyph ranges to the subset and
      # remaps them to the new glyph IDs, splitting a source range into
      # contiguous runs when only some of its glyphs are retained. SVG
      # document payloads are carried verbatim (compressed or plain).
      class Svg
        TAG = "SVG "

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          parsed = parse(data, TAG)
          mapping = context.mapping

          records = []
          docs = {}
          order = []
          parsed[:records].each do |record|
            key = [record[:doc_offset], record[:doc_length]]
            unless docs.key?(key)
              docs[key] = record[:doc_bytes]
              order << key
            end
            new_gids = []
            (record[:start_glyph]..record[:end_glyph]).each do |old_gid|
              new_gid = mapping.new_id(old_gid)
              new_gids << new_gid if new_gid
            end
            next if new_gids.empty?

            new_gids.sort!
            run_start = new_gids.first
            run_end = new_gids.first
            new_gids[1..].each do |gid|
              if gid == run_end + 1
                run_end = gid
              else
                records << { start: run_start, end: run_end, doc: key }
                run_start = run_end = gid
              end
            end
            records << { start: run_start, end: run_end, doc: key }
          end
          return nil if records.empty?

          records.sort_by! { |r| r[:start] }
          records.each_cons(2) do |prev, curr|
            if curr[:start] <= prev[:end]
              RawBytes.fail!(TAG, "overlapping SVG glyph ranges after remapping")
            end
          end

          list_offset = 10
          header_size = 2 + (records.size * 12)
          doc_offsets = {}
          pos = header_size
          order.each do |key|
            doc_offsets[key] = pos
            pos += docs[key].bytesize
          end

          out = String.new(encoding: Encoding::BINARY)
          out << [0, list_offset, 0].pack("nNN")
          out << [records.size].pack("n")
          records.each do |record|
            key = record[:doc]
            out << [record[:start], record[:end], doc_offsets[key],
                    docs[key].bytesize].pack("nnNN")
          end
          order.each { |key| out << docs[key] }
          out
        end

        def self.validate(data, num_glyphs:, tag: TAG)
          parsed = parse(data, tag)
          prev = nil
          parsed[:records].each do |record|
            if record[:start_glyph] > record[:end_glyph]
              RawBytes.fail!(tag, "SVG range start exceeds end")
            end
            if record[:end_glyph] >= num_glyphs
              RawBytes.fail!(tag, "SVG glyph #{record[:end_glyph]} >= numGlyphs")
            end
            if prev && record[:start_glyph] <= prev
              RawBytes.fail!(tag, "SVG glyph ranges overlap or are unsorted")
            end

            prev = record[:end_glyph]
          end
        end

        class << self
          private

          def parse(data, tag)
            RawBytes.fail!(tag, "table too short") if data.bytesize < 10
            version = RawBytes.u16(data, 0, tag)
            RawBytes.fail!(tag, "unsupported SVG version #{version}") unless version.zero?

            list_off = RawBytes.u32(data, 2, tag)
            RawBytes.fail!(tag, "document list offset outside table") if list_off + 2 > data.bytesize

            count = RawBytes.u16(data, list_off, tag)
            entries_start = list_off + 2
            entries_end = entries_start + (count * 12)
            if entries_end > data.bytesize
              RawBytes.fail!(tag, "document index runs past table")
            end

            records = Array.new(count) do |i|
              off = entries_start + (i * 12)
              start_glyph = RawBytes.u16(data, off, tag)
              end_glyph = RawBytes.u16(data, off + 2, tag)
              doc_rel = RawBytes.u32(data, off + 4, tag)
              doc_len = RawBytes.u32(data, off + 8, tag)
              RawBytes.fail!(tag, "range start exceeds end") if start_glyph > end_glyph
              if doc_rel < 2 + (count * 12)
                RawBytes.fail!(tag, "document offset overlaps document index")
              end

              abs = list_off + doc_rel
              if abs + doc_len > data.bytesize
                RawBytes.fail!(tag, "SVG document runs past table")
              end
              { start_glyph: start_glyph, end_glyph: end_glyph,
                doc_offset: doc_rel, doc_length: doc_len,
                doc_bytes: data.byteslice(abs, doc_len) }
            end
            { records: records }
          end
        end
      end
    end
  end
end
