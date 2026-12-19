# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The 'ital' axis is not supported in Google Chrome; variable fonts
      # should not use it yet.
      #
      # Port of Fontspector's `varfont/unsupported_axes` check.
      class VarfontUnsupportedAxesCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar
          return [] unless fvar.axes.any? { |axis| axis.axis_tag.to_s == "ital" }

          [issue(severity: :error,
                 message: "The 'ital' axis is not supported yet in Google Chrome.",
                 location: "fvar.axes.ital")]
        end

        def self.code
          :"varfont/unsupported_axes"
        end
      end
    end
  end
end
