# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # In TrueType fonts the outermost contour should be clockwise and inner
      # contours counter-clockwise; CFF fonts are the opposite.
      #
      # Port of Fontspector's `outline_direction` check.
      class OutlineDirectionCheck < Check
        def self.call(font)
          is_ttf = font.has_table?("glyf")
          wrong_direction = is_ttf ? "counter-clockwise" : "clockwise"
          extractor = is_ttf ? OutlineExtractor.new(font) : nil
          names = GlyphNames.table(font)
          reverse = OutlineGeometry.reverse_codepoints(
            OutlineGeometry.unicode_mappings(font),
          )
          warnings = []
          OutlineGeometry.glyph_count(font).times do |gid|
            name = OutlineGeometry.name_with_codepoint(
              names.name(gid), reverse, gid
            )
            contours = OutlineGeometry.contours(font, gid, extractor: extractor)
            bounds = contours.map { |c| OutlineGeometry.contour_bbox(c) }
            is_within = Array.new(bounds.length) { [] }
            bounds.each_with_index do |my_bounds, i|
              if zero_area?(my_bounds)
                warnings << "#{name} has a path with no bounds " \
                            "(probably a single point)"
                next
              end
              bounds.each_with_index do |their_bounds, j|
                next if i == j
                next if zero_area?(their_bounds)

                is_within[j] << i if contains_rect?(my_bounds, their_bounds)
              end
            end
            contours.each_with_index do |contour, i|
              next unless is_within[i].empty?

              area = OutlineGeometry.contour_area(contour)
              wrong = is_ttf ? area > 0.0 : area < 0.0
              warnings << "#{name} has a #{wrong_direction} outer contour" if wrong
            end
          end
          return [] if warnings.empty?

          bullets = warnings.map { |w| "* #{w}" }.join("\n")
          [issue(
            severity: :warning,
            message: "The following glyphs have a #{wrong_direction} outer " \
                     "contour:\n\n#{bullets}",
            location: "outlines",
          )]
        end

        def self.zero_area?(rect)
          (rect[2] - rect[0]) * (rect[3] - rect[1]) == 0.0
        end
        private_class_method :zero_area?

        def self.contains_rect?(outer, inner)
          outer[0] <= inner[0] && outer[1] <= inner[1] &&
            outer[2] >= inner[2] && outer[3] >= inner[3]
        end
        private_class_method :contains_rect?

        def self.code
          :outline_direction
        end
      end
    end
  end
end
