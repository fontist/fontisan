# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/metadata/broken_links` check.
      #
      # Fontspector applies this check to MDPB side-car files in a
      # collection; the per-font audit has no such file context, so it skips
      # (emits no issues).
      class GooglefontsMetadataBrokenLinksCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/metadata/broken_links"
        end
      end
    end
  end
end
