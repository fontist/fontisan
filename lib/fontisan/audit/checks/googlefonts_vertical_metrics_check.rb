# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Google Fonts vertical metrics schema.
      #
      # Port of Fontspector's `googlefonts/vertical_metrics` check. The audit
      # runs offline (as Fontspector with skip_network): the Google Fonts
      # onboarding lookup is skipped and CJK fonts are not checked.
      class GooglefontsVerticalMetricsCheck < Check
        def self.call(font)
          raise "Font lacks a family name" if FontFacts.best_familyname(font).nil?
          return [] if FontFacts.cjk_font?(font)

          head = font.table("head")
          os2 = font.table("OS/2")
          hhea = font.table("hhea")
          upm = head.units_per_em.to_i
          os2_typo_ascender = os2.s_typo_ascender.to_i
          os2_typo_descender = os2.s_typo_descender.to_i
          os2_typo_linegap = os2.s_typo_line_gap.to_i
          hhea_ascent = hhea.ascent.to_i
          hhea_descent = hhea.descent.to_i
          hhea_linegap = hhea.line_gap.to_i

          issues = []
          unless os2_typo_linegap.zero?
            issues << issue(severity: :error,
                            message: "OS/2.sTypoLineGap is #{os2_typo_linegap}; it should be 0",
                            location: "OS/2.sTypoLineGap")
          end
          unless hhea_linegap.zero?
            issues << issue(severity: :error,
                            message: "hhea.lineGap is #{hhea_linegap}; it should be 0",
                            location: "hhea.lineGap")
          end

          hhea_sum = (hhea_ascent + hhea_descent.abs + hhea_linegap).to_f / upm
          hhea_sum_value = (hhea_sum * upm).to_i
          if hhea_sum < 1.2
            issues << issue(
              severity: :error,
              message: "The sum of hhea.ascender + abs(hhea.descender) + " \
                       "hhea.lineGap is #{hhea_sum_value} when it should be at " \
                       "least #{(upm * 1.2).to_i}",
              location: "hhea.ascender",
            )
          elsif hhea_sum > 2.0
            issues << issue(
              severity: :error,
              message: "The sum of hhea.ascender + abs(hhea.descender) + " \
                       "hhea.lineGap is #{hhea_sum_value} when it should be at " \
                       "most #{(upm * 2.0).to_i}",
              location: "hhea.ascender",
            )
          elsif hhea_sum > 1.5
            issues << issue(
              severity: :warning,
              message: "We recommend the absolute sum of the hhea metrics " \
                       "should be between 1.2-1.5x of the font's upm. This font " \
                       "has #{hhea_sum}x (#{hhea_sum_value})",
              location: "hhea.ascender",
            )
          end

          if os2_typo_ascender.negative?
            issues << issue(
              severity: :error,
              message: "OS/2.sTypoAscender is #{os2_typo_ascender}; it must be " \
                       "strictly positive",
              location: "OS/2.sTypoAscender",
            )
          end
          if hhea_ascent <= 0
            issues << issue(
              severity: :error,
              message: "hhea.ascent is #{hhea_ascent}; it must be strictly positive",
              location: "hhea.ascent",
            )
          end
          if os2_typo_descender.positive?
            issues << issue(
              severity: :error,
              message: "OS/2.sTypoDescender is #{os2_typo_descender}; it must be " \
                       "negative or zero",
              location: "OS/2.sTypoDescender",
            )
          end
          if hhea_descent.positive?
            issues << issue(
              severity: :error,
              message: "hhea.descender is #{hhea_descent}; it must be negative or zero",
              location: "hhea.descender",
            )
          end
          issues
        end

        def self.code
          :"googlefonts/vertical_metrics"
        end
      end
    end
  end
end
