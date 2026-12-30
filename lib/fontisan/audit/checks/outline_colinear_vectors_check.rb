# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Consecutive line segments with the same angle usually mean an outline
      # point was added by accident.
      #
      # Port of Fontspector's `outline_colinear_vectors` check.
      class OutlineColinearVectorsCheck < Check
        EPSILON = 0.1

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
                nxt = segs[(i + 1) % segs.length]
                next unless prev[0] == :line && nxt[0] == :line

                prev_angle = Math.atan2(prev[4] - prev[2], prev[3] - prev[1])
                next_angle = Math.atan2(nxt[4] - nxt[2], nxt[3] - nxt[1])
                next unless (prev_angle - next_angle).abs < EPSILON

                warnings << [name, prev, nxt]
              end
              return [] if warnings.length > 100
            end
          end
          return [] if warnings.empty?

          bullets = warnings.map do |name, prev, nxt|
            "* #{name}: from #{pt(prev, 1)} to #{pt(prev, 3)} is colinear " \
              "with segment from #{pt(prev, 3)} to #{pt(nxt, 3)}"
          end.join("\n")
          [issue(
            severity: :warning,
            message: "The following glyphs have colinear vectors:\n\n#{bullets}",
            location: "outlines",
          )]
        end

        # Point at coordinate pair index 1 (p0) or 3 (p1) of a line segment.
        def self.pt(seg, index)
          OutlineGeometry.pt_debug(seg[index], seg[index + 1])
        end
        private_class_method :pt

        def self.code
          :outline_colinear_vectors
        end
      end
    end
  end
end
