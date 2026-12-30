# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Two path segments sharing the same start and end coordinates
      # (in either direction) overlap.
      #
      # Port of Fontspector's `overlapping_path_segments` check.
      class OverlappingPathSegmentsCheck < Check
        def self.call(font)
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
            seen = {}
            OutlineGeometry.contours(font, gid, extractor: extractor).each do |contour|
              contour.segments.each do |seg|
                start = OutlineGeometry.seg_startpoint(seg).map(&:round)
                finish = OutlineGeometry.seg_endpoint(seg).map(&:round)
                normal = [start[0], start[1], finish[0], finish[1]]
                flipped = [finish[0], finish[1], start[0], start[1]]
                if seen.key?(normal) || seen.key?(flipped)
                  warnings << "#{name}: #{OutlineGeometry.seg_debug(seg)} has " \
                              "the same coordinates as a previous segment."
                end
                seen[normal] = true
              end
            end
          end
          return [] if warnings.empty?

          bullets = warnings.map { |w| "* #{w}" }.join("\n")
          [issue(
            severity: :warning,
            message: "The following glyphs have overlapping path segments:" \
                     "\n\n#{bullets}",
            location: "outlines",
          )]
        end

        def self.code
          :overlapping_path_segments
        end
      end
    end
  end
end
