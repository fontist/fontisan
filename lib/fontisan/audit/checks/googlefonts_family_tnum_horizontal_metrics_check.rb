# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/family/tnum_horizontal_metrics` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class GooglefontsFamilyTnumHorizontalMetricsCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/family/tnum_horizontal_metrics"
        end
      end
    end
  end
end
