# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2.usWeightClass should match the default value of the wght axis.
      #
      # Port of Fontspector's `opentype/weight_class_fvar` check.
      class OpentypeWeightClassFvarCheck < Check
        WGHT = "wght"

        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          axis = fvar.axes.find { |a| a.axis_tag == WGHT }
          return [] unless axis

          os2 = font.has_table?("OS/2") ? font.table("OS/2") : nil
          return [] unless os2

          fvar_value = axis.default_value
          os2_value = os2.us_weight_class
          return [] if os2_value == fvar_value.to_i

          [issue(severity: :error,
                 message: "OS/2 usWeightClass is #{os2_value}, but fvar default " \
                          "is #{format_number(fvar_value)}",
                 location: "OS/2.usWeightClass")]
        end

        def self.format_number(value)
          value == value.to_i ? value.to_i.to_s : value.to_s
        end
        private_class_method :format_number

        def self.code
          :"opentype/weight_class_fvar"
        end
      end
    end
  end
end
