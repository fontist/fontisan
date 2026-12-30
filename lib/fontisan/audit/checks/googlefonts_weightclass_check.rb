# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2 usWeightClass must match the font's best SubFamily name.
      #
      # Port of Fontspector's `googlefonts/weightclass` check.
      class GooglefontsWeightclassCheck < Check
        def self.call(font)
          return [] unless font.has_table?("OS/2")

          os2 = font.table("OS/2")
          return [] unless os2

          value = os2.us_weight_class.to_i
          expected = ExpectedFont.build_name_table(font).weight_class
          return [] if expected.nil?

          style_name = FontStyle.best_subfamilyname(font) || "Regular"
          is_variable = font.has_table?("fvar")
          is_true_type = font.has_table?("glyf")
          issues = []
          if is_variable
            if value != expected
              issues << mismatch(style_name, expected, value)
            end
          elsif style_name.include?("Thin")
            if is_true_type && ![100, 250].include?(value)
              issues << mismatch(style_name, expected, value)
            end
            if !is_true_type && value != 250
              issues << mismatch(style_name, 250, value)
            end
          elsif style_name.include?("ExtraLight")
            if is_true_type && ![200, 275].include?(value)
              issues << mismatch(style_name, expected, value)
            end
            if !is_true_type && value != 275
              issues << mismatch(style_name, 275, value)
            end
          elsif value != expected
            issues << mismatch(style_name, expected, value)
          end
          issues
        end

        def self.mismatch(style_name, expected, value)
          issue(
            severity: :error,
            message: "Best SubFamily name is '#{style_name}'. Expected OS/2 " \
                     "usWeightClass is #{expected}, got #{value}.",
            location: "OS/2.usWeightClass",
          )
        end
        private_class_method :mismatch

        def self.code
          :"googlefonts/weightclass"
        end
      end
    end
  end
end
