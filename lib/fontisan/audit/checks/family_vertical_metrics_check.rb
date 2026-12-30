# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `family/vertical_metrics` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class FamilyVerticalMetricsCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"family/vertical_metrics"
        end
      end
    end
  end
end
