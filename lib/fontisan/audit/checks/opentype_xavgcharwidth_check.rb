# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2.xAvgCharWidth must match the average (OS/2 v3+) or weighted
      # lowercase (OS/2 v0-2) glyph advance widths.
      #
      # Port of Fontspector's `opentype/xavgcharwidth` check.
      class OpentypeXavgcharwidthCheck < Check
        AVG_CHAR_WEIGHTS = [
          ["a", 64], ["b", 14], ["c", 27], ["d", 35], ["e", 100], ["f", 20],
          ["g", 14], ["h", 42], ["i", 63], ["j", 3], ["k", 6], ["l", 35],
          ["m", 20], ["n", 56], ["o", 56], ["p", 17], ["q", 4], ["r", 49],
          ["s", 56], ["t", 71], ["u", 31], ["v", 10], ["w", 18], ["x", 3],
          ["y", 18], ["z", 2], [" ", 166]
        ].freeze

        def self.call(font)
          os2 = font.table("OS/2")
          hmtx = font.table("hmtx")
          hhea = font.table("hhea")
          maxp = font.table("maxp")
          unless hmtx.parsed?
            hmtx.parse_with_context(hhea.number_of_h_metrics,
                                    maxp.num_glyphs)
          end
          rule, expected = compute_expected(font, os2, hmtx)
          actual = os2.x_avg_char_width
          difference = (expected.to_i - actual.to_i).abs
          return [] if difference.zero?

          if difference <= 10
            [issue(severity: :info,
                   message: common_message(actual, expected, rule) +
                     " These are similar values, which may be a symptom of " \
                     "the slightly different calculation of the xAvgCharWidth " \
                     "value in font editors. There's further discussion on " \
                     "this at https://github.com/fonttools/fontbakery/issues/1622",
                   location: "OS/2.xAvgCharWidth")]
          else
            [issue(severity: :warning,
                   message: common_message(actual, expected, rule) +
                     " This may indicate a problem with the font editor or " \
                     "the font compiler.",
                   location: "OS/2.xAvgCharWidth")]
          end
        end

        def self.common_message(actual, expected, rule)
          "OS/2 xAvgCharWidth is #{actual} but it should be #{expected} " \
            "which corresponds to #{rule}."
        end
        private_class_method :common_message

        def self.compute_expected(font, os2, hmtx)
          if os2.version.to_i >= 3
            advances = hmtx.h_metrics.map { |m| m[:advance_width].to_i }
              .select(&:positive?)
            if advances.empty?
              raise "No non-zero width glyphs in font for average character " \
                    "width calculation"
            end

            ["the average of the widths of all glyphs in the font",
             advances.sum / advances.size]
          else
            cmap = font.table("cmap")
            mappings = cmap.unicode_mappings
            ids = AVG_CHAR_WEIGHTS.map { |char, _| mappings[char.ord] }
            if ids.any?(&:nil?)
              raise "Missing glyph in font for average character width " \
                    "calculation"
            end

            advances = ids.zip(AVG_CHAR_WEIGHTS).map do |gid, (_, weight)|
              metric = hmtx.metric_for(gid)
              (metric ? metric[:advance_width].to_i : 0) * weight
            end
            ["the weighted average of the widths of the latin lowercase " \
             "glyphs in the font", advances.sum / 1000]
          end
        end
        private_class_method :compute_expected

        def self.code
          :"opentype/xavgcharwidth"
        end
      end
    end
  end
end
