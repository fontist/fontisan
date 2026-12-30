# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # U+0674 ARABIC LETTER HIGH HAMZA is a base letter, not a mark, and
      # should have roughly the outline area of U+0621 ARABIC LETTER HAMZA.
      #
      # Port of Fontspector's `arabic_high_hamza` check.
      class ArabicHighHamzaCheck < Check
        ARABIC_LETTER_HAMZA = 0x0621
        ARABIC_LETTER_HIGH_HAMZA = 0x0674

        def self.call(font)
          mappings = OutlineGeometry.unicode_mappings(font).to_h
          return [] unless mappings.key?(ARABIC_LETTER_HIGH_HAMZA) &&
            mappings.key?(ARABIC_LETTER_HAMZA)

          extractor = font.has_table?("glyf") ? OutlineExtractor.new(font) : nil
          high_gid = mappings[ARABIC_LETTER_HIGH_HAMZA]
          hamza_gid = mappings[ARABIC_LETTER_HAMZA]
          high_name = GlyphNames.name(font, high_gid)
          problems = []

          if GdefClasses.glyph_class(font, high_gid) == 3
            problems << issue(
              severity: :error,
              message: "#{high_name} is defined in GDEF as a mark (class 3).",
              location: "GDEF.glyphClassDef",
            )
          end

          high_area = area_pen(OutlineGeometry.contours(font, high_gid, extractor: extractor))
          hamza_area = area_pen(OutlineGeometry.contours(font, hamza_gid, extractor: extractor))
          ratio = hamza_area == 0.0 ? 0.0 : (high_area - hamza_area) / hamza_area
          if ratio.abs > 0.1
            problems << issue(
              severity: :error,
              message: "The arabic letter high hamza (U+0674) should have " \
                       "roughly the same size the arabic letter hamza " \
                       "(U+0621), but a different glyph outline area was " \
                       "detected.",
              location: "outlines",
            )
          end
          problems
        end

        # Fontspector's AreaPen, accumulated in f64.
        def self.area_pen(contours)
          area = 0.0
          contours.each do |contour|
            p0x = contour.start_x
            p0y = contour.start_y
            contour.segments.each do |seg|
              x = y = nil
              case seg[0]
              when :line
                x = seg[3]
                y = seg[4]
              when :quad
                cx = seg[3]
                cy = seg[4]
                x = seg[5]
                y = seg[6]
                x1 = cx - p0x
                y1 = cy - p0y
                x2 = x - p0x
                y2 = y - p0y
                area -= (x2 * y1 - x1 * y2) / 3.0
              else
                cx0 = seg[3]
                cy0 = seg[4]
                cx1 = seg[5]
                cy1 = seg[6]
                x = seg[7]
                y = seg[8]
                x1 = cx0 - p0x
                y1 = cy0 - p0y
                x2 = cx1 - p0x
                y2 = cy1 - p0y
                x3 = x - p0x
                y3 = y - p0y
                area -= (x1 * (-y2 - y3) + x2 * (y1 - 2.0 * y3) +
                         x3 * (y1 + 2.0 * y2)) * 0.15
              end
              area -= (x - p0x) * (y + p0y) * 0.5
              p0x = x
              p0y = y
            end
          end
          area
        end
        private_class_method :area_pen

        def self.code
          :arabic_high_hamza
        end
      end
    end
  end
end
