# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/metadata/regular_is_400` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class GooglefontsMetadataRegularIs400Check < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/metadata/regular_is_400"
        end
      end
    end
  end
end
