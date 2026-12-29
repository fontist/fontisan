# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # VORG strategy: filter vertical-origin records to the subset, remap
      # glyph IDs, and keep them sorted by glyph index.
      class Vorg
        TAG = "VORG"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          parsed = parse(data, TAG)
          records = parsed[:records].filter_map do |gid, y|
            new_gid = context.mapping.new_id(gid)
            [new_gid, y] if new_gid
          end
          records.sort_by!(&:first)

          out = String.new(encoding: Encoding::BINARY)
          out << [parsed[:major], parsed[:minor]].pack("nn")
          out << [parsed[:default_y]].pack("s>")
          out << [records.size].pack("n")
          records.each { |gid, y| out << [gid].pack("n") << [y].pack("s>") }
          out
        end

        def self.validate(data, num_glyphs:, tag: TAG)
          parsed = parse(data, tag)
          prev = nil
          parsed[:records].each do |record|
            gid = record.first
            RawBytes.fail!(tag, "glyph #{gid} >= numGlyphs") if gid >= num_glyphs
            RawBytes.fail!(tag, "records are not sorted by glyph index") if prev && gid <= prev

            prev = gid
          end
        end

        class << self
          private

          def parse(data, tag)
            RawBytes.fail!(tag, "table too short") if data.bytesize < 8
            major = RawBytes.u16(data, 0, tag)
            minor = RawBytes.u16(data, 2, tag)
            RawBytes.fail!(tag, "unsupported VORG version #{major}.#{minor}") unless major == 1 && minor.zero?

            default_y = RawBytes.i16(data, 4, tag)
            count = RawBytes.u16(data, 6, tag)
            RawBytes.fail!(tag, "record array runs past table") if 8 + (count * 4) > data.bytesize

            records = Array.new(count) do |i|
              off = 8 + (i * 4)
              [RawBytes.u16(data, off, tag), RawBytes.i16(data, off + 2, tag)]
            end
            { major: major, minor: minor, default_y: default_y, records: records }
          end
        end
      end
    end
  end
end
