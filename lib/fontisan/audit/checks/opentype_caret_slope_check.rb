# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # hhea.caretSlopeRise and hhea.caretSlopeRun must match post.italicAngle.
      #
      # Port of Fontspector's `opentype/caret_slope` check.
      class OpentypeCaretSlopeCheck < Check
        def self.call(font)
          post_italic_angle = font.table("post").italic_angle
          upem = font.table("head").units_per_em
          hhea = font.table("hhea")
          run = hhea.caret_slope_run
          rise = hhea.caret_slope_rise
          if rise.zero?
            return [issue(
              severity: :error,
              message: "caretSlopeRise must not be zero. Set it to 1 for " \
                       "upright fonts.",
              location: "hhea.caretSlopeRise",
            )]
          end
          hhea_angle = Math.atan2(-run.to_f, rise.to_f) * 180.0 / Math::PI
          expected_run = (-Math.tan(post_italic_angle * Math::PI / 180.0) *
                          upem.to_f).round
          expected_rise = expected_run.zero? ? 1 : upem
          return [] if (post_italic_angle - hhea_angle).abs <= 0.1

          [issue(
            severity: :warning,
            message: "hhea.caretSlopeRise and hhea.caretSlopeRun do not match " \
                     "with post.italicAngle.\nGot caretSlopeRise: #{rise}, " \
                     "caretSlopeRun: #{run}, expected caretSlopeRise: " \
                     "#{expected_rise}, caretSlopeRun: #{expected_run}",
            location: "hhea.caretSlopeRise",
          )]
        end

        def self.code
          :"opentype/caret_slope"
        end
      end
    end
  end
end
