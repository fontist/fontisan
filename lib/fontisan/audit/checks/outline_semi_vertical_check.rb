# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Nearly-horizontal or nearly-vertical line segments (disabled for
      # variable and italic fonts).
      #
      # Port of Fontspector's `outline_semi_vertical` check.
      class OutlineSemiVerticalCheck < Check
        TOLERANCE = 0.5
        EXPECTED = [-180.0, -90.0, 0.0, 90.0, 180.0].freeze

        def self.call(font)
          return [] if font.has_table?("fvar")
          return [] if italic?(font)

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
              contour.segments.each do |seg|
                next unless seg[0] == :line

                angle = to_degrees(Math.atan2(seg[4] - seg[2], seg[3] - seg[1]))
                EXPECTED.each do |expected|
                  next unless close_but_not_on?(angle, expected, TOLERANCE)

                  warnings << [name, seg, angle, expected]
                end
              end
            end
          end
          return [] if warnings.empty?

          bullets = warnings.map do |name, seg, angle, expected|
            "* #{name}: #{OutlineGeometry.seg_debug(seg)} " \
              "(angle: #{OutlineGeometry.f64_fixed2(angle)} degrees, " \
              "expected: #{OutlineGeometry.f64_fixed2(expected)} degrees)"
          end.join("\n")
          [issue(
            severity: :warning,
            message: "The following glyphs have semi-vertical/semi-horizontal " \
                     "lines:\n\n#{bullets}",
            location: "outlines",
          )]
        end

        # Fontspector TestFont#is_italic: OS/2 fsSelection ITALIC, head
        # macStyle ITALIC, a FULL_NAME containing "italic", or a non-zero
        # post italicAngle.
        def self.italic?(font)
          os2 = font.has_table?("OS/2") ? font.table("OS/2") : nil
          return true if os2 && (os2.fs_selection.to_i & 0x0001) != 0

          head = font.has_table?("head") ? font.table("head") : nil
          return true if head && (head.mac_style.to_i & 0x0002) != 0

          name = font.has_table?("name") ? font.table("name") : nil
          if name
            name.decode_all_strings
            name.name_records.each do |rec|
              next unless rec.name_id == 4

              string = rec.string
              return true if string&.downcase&.include?("italic")
            end
          end
          post = font.has_table?("post") ? font.table("post") : nil
          return true if post && post.italic_angle.to_f != 0.0

          false
        rescue StandardError
          false
        end
        private_class_method :italic?

        def self.to_degrees(radians)
          radians * (180.0 / Math::PI)
        end
        private_class_method :to_degrees

        def self.close_but_not_on?(actual, expected, epsilon)
          (actual - expected).abs <= epsilon && actual != expected
        end
        private_class_method :close_but_not_on?

        def self.code
          :outline_semi_vertical
        end
      end
    end
  end
end
