# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `varfont/consistent_axes` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class VarfontConsistentAxesCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"varfont/consistent_axes"
        end
      end
    end
  end
end
