# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/license/OFL_body_text` check.
      #
      # Fontspector applies this check to LICENSE side-car files in a
      # collection; the per-font audit has no such file context, so it skips
      # (emits no issues).
      class GooglefontsLicenseOflBodyTextCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/license/OFL_body_text"
        end
      end
    end
  end
end
