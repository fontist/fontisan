# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Parametric axes must carry the fvar HIDDEN_AXIS flag.
      #
      # Port of Fontspector's `googlefonts/parametric_axes_hidden` check.
      class GooglefontsParametricAxesHiddenCheck < Check
        HIDDEN_AXIS = 0x0001
        PARAMETRIC_AXES = {
          "XOPQ" => "Thick Stroke",
          "XTRA" => "Counter Width",
          "XTFI" => "X transparent figures",
          "YOPQ" => "Thin Stroke",
          "YTAS" => "Ascender Height",
          "YTDE" => "Descender Depth",
          "YTFI" => "Figure Height",
          "YTLC" => "Lowercase Height",
          "YTUC" => "Uppercase Height",
        }.freeze

        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          fvar.axes.filter_map do |axis|
            tag = axis.axis_tag.to_s
            display_name = PARAMETRIC_AXES[tag]
            next unless display_name
            next unless (axis.flags.to_i & HIDDEN_AXIS).zero?

            issue(
              severity: :error,
              message: "Parametric axis '#{tag}' (#{display_name}) does not " \
                       "have the HIDDEN_AXIS flag set. Parametric axes " \
                       "should be hidden from end users.",
              location: "fvar.axes.#{tag}",
            )
          end
        end

        def self.code
          :"googlefonts/parametric_axes_hidden"
        end
      end
    end
  end
end
