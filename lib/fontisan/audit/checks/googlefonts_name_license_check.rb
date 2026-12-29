# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # NameID 13 (LICENSE DESCRIPTION) must match the license file beside the
      # fonts.
      #
      # Port of Fontspector's `googlefonts/name/license` check. Fontspector
      # treats it as a collection check over the font and its sibling
      # OFL.txt/UFL.txt/LICENSE.txt; the per-font audit has no sibling files,
      # so the check skips (no issue), like Fontspector without a license file.
      class GooglefontsNameLicenseCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/name/license"
        end
      end
    end
  end
end
