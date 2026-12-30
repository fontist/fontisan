# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/axes_match` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class GooglefontsAxesMatchCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/axes_match"
        end
      end
    end
  end
end
