# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Heuristically detects outline segments forming a very small angle.
      #
      # Port of Fontspector's `outline_jaggy_segments` check.
      class OutlineJaggySegmentsCheck < Check
        JAG_ANGLE = 0.25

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

              segs.each_with_index do |prev, i|
                cur = segs[(i + 1) % segs.length]
                in_x, in_y = OutlineGeometry.seg_deriv(prev, 1.0)
                in_x = -in_x
                in_y = -in_y
                out_x, out_y = OutlineGeometry.seg_deriv(cur, 0.0)
                in_len2 = in_x * in_x + in_y * in_y
                out_len2 = out_x * out_x + out_y * out_y
                next if in_len2 * out_len2 == 0.0

                dot = in_x * out_x + in_y * out_y
                angle = dot / (Math.sqrt(in_len2) * Math.sqrt(out_len2))
                next unless angle >= -1.0 && angle <= 1.0

                jag_angle = Math.acos(angle)
                next if jag_angle.abs > JAG_ANGLE || jag_angle == 0.0

                degrees = to_degrees(jag_angle)
                warnings << [name, prev, cur, degrees]
              end
            end
          end
          return [] if warnings.empty?

          bullets = warnings.map do |name, prev, cur, degrees|
            "* #{name}: #{OutlineGeometry.seg_debug(prev)}/" \
              "#{OutlineGeometry.seg_debug(cur)} = " \
              "#{OutlineGeometry.f64_degrees(degrees)} degrees"
          end.join("\n")
          [issue(
            severity: :warning,
            message: "The following glyphs have jaggy segments:\n\n#{bullets}",
            location: "outlines",
          )]
        end

        def self.to_degrees(radians)
          radians * (180.0 / Math::PI)
        end
        private_class_method :to_degrees

        def self.code
          :outline_jaggy_segments
        end
      end
    end
  end
end
