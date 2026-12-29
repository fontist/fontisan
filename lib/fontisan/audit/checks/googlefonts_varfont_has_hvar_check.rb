# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Variable fonts must have an HVAR table on Google Fonts.
      #
      # Port of Fontspector's `googlefonts/varfont/has_HVAR` check.
      class GooglefontsVarfontHasHvarCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")
          return [] if font.has_table?("HVAR")

          [issue(
            severity: :error,
            message: "All variable fonts on the Google Fonts collection must " \
                     "have a properly set HVAR table in order to avoid costly " \
                     "text-layout operations on certain platforms.",
            location: "HVAR",
          )]
        end

        def self.code
          :"googlefonts/varfont/has_HVAR"
        end
      end
    end
  end
end
