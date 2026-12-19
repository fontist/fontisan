# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The .notdef glyph (GID 0) must be named .notdef (where the font
      # stores names), have a drawing with a sensible contour count and a
      # non-zero advance width.
      #
      # Port of Fontspector's `mandatory_glyphs` check.
      class MandatoryGlyphsCheck < Check
        def self.call(font)
          issues = []
          issues.concat(check_name(font))
          issues.concat(check_contours(font))
          issues.concat(check_advance_width(font))
          issues
        end

        def self.check_name(font)
          names = glyph_names(font)
          return [] if names.empty?
          return [] if names[0] == ".notdef"

          notdef_gid = names.index(".notdef")
          if notdef_gid
            [issue(severity: :warning,
                   message: "The '.notdef' glyph should be the font's first glyph.",
                   location: "glyph.0.name")]
          else
            [issue(severity: :warning,
                   message: "Font should contain the '.notdef' glyph.",
                   location: "glyph.0.name")]
          end
        end
        private_class_method :check_name

        def self.glyph_names(font)
          return [] unless font.has_table?("post")

          post = font.table("post")
          names = post.respond_to?(:glyph_names) ? post.glyph_names : nil
          Array(names).map(&:to_s)
        end
        private_class_method :glyph_names

        def self.check_contours(font)
          count = contour_count(font)
          case count
          when 0
            [issue(severity: :error,
                   message: "The '.notdef' glyph should contain a drawing, " \
                            "but it is blank.",
                   location: "glyph.0.outline")]
          when 1, 2
            []
          when 3
            [issue(severity: :info,
                   message: ".notdef has 3 contours. It might be a black box " \
                            "with a white question mark.",
                   location: "glyph.0.outline")]
          when 4
            [issue(severity: :info,
                   message: ".notdef has 4 contours. It might be a TOFU with " \
                            "a question mark.",
                   location: "glyph.0.outline")]
          when 5
            [issue(severity: :info,
                   message: ".notdef has 5 contours. It looks like it is a " \
                            "TOFU with a cross.",
                   location: "glyph.0.outline")]
          else
            [issue(severity: :warning,
                   message: ".notdef is expected to have a few contours only, " \
                            "but this has #{count}. Best practice is a simple " \
                            "TOFU or question mark in a box.",
                   location: "glyph.0.outline")]
          end
        end
        private_class_method :check_contours

        def self.contour_count(font)
          outline = GlyphAccessor.new(font).outline_for_id(0)
          outline ? outline.contours.size : 0
        rescue StandardError
          0
        end
        private_class_method :contour_count

        def self.check_advance_width(font)
          hmtx = font.table("hmtx")
          hhea = font.table("hhea")
          maxp = font.table("maxp")
          return [] unless hmtx && hhea && maxp

          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          metric = hmtx.metric_for(0)
          return [] if metric.nil? || metric[:advance_width].to_i.positive?

          [issue(severity: :error,
                 message: ".notdef is expected to have a width.",
                 location: "hmtx.advanceWidth.0")]
        end
        private_class_method :check_advance_width

        def self.code
          :mandatory_glyphs
        end
      end
    end
  end
end
