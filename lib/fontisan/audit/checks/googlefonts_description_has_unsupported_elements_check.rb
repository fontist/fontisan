# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/description/has_unsupported_elements` check.
      #
      # Fontspector applies this check to DESC side-car files in a
      # collection; the per-font audit has no such file context, so it skips
      # (emits no issues).
      class GooglefontsDescriptionHasUnsupportedElementsCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/description/has_unsupported_elements"
        end
      end
    end
  end
end
