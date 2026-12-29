# frozen_string_literal: true

module Fontisan
  module Audit
    # Minimal GDEF readers shared by the audit checks: glyph classes from
    # GlyphClassDef and the ligature caret coverage. Malformed GDEF data reads
    # as absent (a zero class for every glyph), matching Fontspector's
    # `gdef_class` fallback.
    module GdefClasses
      class << self
        # The glyph class of +gid+ (0 when unlisted or unreadable).
        def glyph_class(font, gid)
          glyph_classes(font).fetch(gid, 0)
        end

        # { glyph_id => class } from the GDEF GlyphClassDef.
        def glyph_classes(font)
          data = font.table_data("GDEF")
          return {} unless valid_header?(data)

          class_off = data.byteslice(4, 2).unpack1("n")
          return {} if class_off.zero?

          parse_class_def(data, class_off) || {}
        end

        # [has_carets, coverage_glyph_ids] from the GDEF LigCaretList, or nil
        # when the GDEF has no readable LigCaretList.
        def lig_caret_list(font)
          data = font.table_data("GDEF")
          return nil unless valid_header?(data)

          lig_off = data.byteslice(8, 2).unpack1("n")
          return nil if lig_off.zero? || lig_off + 4 > data.bytesize

          coverage_off, count = data.byteslice(lig_off, 4).unpack("nn")
          coverage = parse_coverage(data, lig_off + coverage_off)
          return nil unless coverage

          [count.positive?, coverage]
        end

        private

        def valid_header?(data)
          return false if data.nil? || data.bytesize < 12

          major, minor = data.byteslice(0, 4).unpack("nn")
          return false unless major == 1 && [0, 2, 3].include?(minor)
          return false if minor >= 2 && data.bytesize < 14
          return false if minor >= 3 && data.bytesize < 18

          true
        end

        def parse_class_def(data, off)
          return nil if off + 4 > data.bytesize

          format = data.byteslice(off, 2).unpack1("n")
          if format == 1
            start, count = data.byteslice(off + 2, 4).unpack("nn")
            return nil if start + count > 65_536

            bytes = data.byteslice(off + 6, count * 2)
            return nil unless bytes && bytes.bytesize == count * 2

            bytes.unpack("n*").each_with_index.to_h { |cls, i| [start + i, cls] }
          elsif format == 2
            count = data.byteslice(off + 2, 2).unpack1("n")
            bytes = data.byteslice(off + 4, count * 6)
            return nil unless bytes && bytes.bytesize == count * 6

            out = {}
            bytes.unpack("n*").each_slice(3) do |first, last, cls|
              next if first > last

              (first..last).each { |g| out[g] = cls }
            end
            out
          end
        end

        def parse_coverage(data, off)
          return nil if off + 4 > data.bytesize

          format = data.byteslice(off, 2).unpack1("n")
          if format == 1
            count = data.byteslice(off + 2, 2).unpack1("n")
            bytes = data.byteslice(off + 4, count * 2)
            return nil unless bytes && bytes.bytesize == count * 2

            bytes.unpack("n*")
          elsif format == 2
            count = data.byteslice(off + 2, 2).unpack1("n")
            bytes = data.byteslice(off + 4, count * 6)
            return nil unless bytes && bytes.bytesize == count * 6

            glyphs = []
            bytes.unpack("n*").each_slice(3) do |first, last, _idx|
              next if first > last

              (first..last).each { |g| glyphs << g }
            end
            glyphs
          end
        end
      end
    end
  end
end
