# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/metadata/unreachable_subsetting` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class GooglefontsMetadataUnreachableSubsettingCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/metadata/unreachable_subsetting"
        end
      end
    end
  end
end
