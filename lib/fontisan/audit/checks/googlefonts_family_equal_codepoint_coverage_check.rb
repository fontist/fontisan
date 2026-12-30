# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/family/equal_codepoint_coverage` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class GooglefontsFamilyEqualCodepointCoverageCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/family/equal_codepoint_coverage"
        end
      end
    end
  end
end
