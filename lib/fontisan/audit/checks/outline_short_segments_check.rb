# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Outline segments shorter than 3 units or 0.6% of the outline length.
      #
      # Port of Fontspector's `outline_short_segments` check.
      class OutlineShortSegmentsCheck < Check
        ABSOLUTE_EPSILON = 3.0
        RELATIVE_EPSILON = 0.006
        ACCURACY = 0.01

        def self.call(font)
          return [] if font.has_table?("fvar")

          extractor = font.has_table?("glyf") ? OutlineExtractor.new(font) : nil
          names = GlyphNames.table(font)
          reverse = OutlineGeometry.reverse_codepoints(
            OutlineGeometry.unicode_mappings(font),
          )
          warnings = []
          OutlineGeometry.glyph_count(font).times do |gid|
            name = OutlineGeometry.name_with_codepoint(
              names.name(gid), reverse, gid
            )
            OutlineGeometry.contours(font, gid, extractor: extractor).each do |contour|
              segs = contour.segments
              next if segs.empty?

              total = OutlineGeometry.contour_perimeter(contour, ACCURACY)
              prev_was_line = segs[-1][0] == :line
              segs.each do |seg|
                len = OutlineGeometry.seg_arclen(seg, ACCURACY)
                if short_segment?(len, seg[0], total, prev_was_line)
                  warnings << [name, seg, len, total]
                end
                prev_was_line = seg[0] == :line
              end
              return [] if warnings.length > 100
            end
          end
          return [] if warnings.empty?

          bullets = warnings.map do |name, seg, len, total|
            "* #{name} contains a short segment #{OutlineGeometry.seg_debug(seg)} " \
              "(length: #{OutlineGeometry.f64_fixed2(len)}, total outline: " \
              "#{OutlineGeometry.f64_fixed2(total)})"
          end.join("\n")
          [issue(
            severity: :warning,
            message: "The following glyphs have short segments:\n\n#{bullets}",
            location: "outlines",
          )]
        end

        def self.short_segment?(len, kind, total_length, prev_was_line)
          return true if len <= 1.0e-9

          short_seg = len < ABSOLUTE_EPSILON ||
            len < RELATIVE_EPSILON * total_length
          current_is_curve = kind != :line
          short_seg && (prev_was_line || current_is_curve)
        end
        private_class_method :short_segment?

        def self.code
          :outline_short_segments
        end
      end
    end
  end
end
