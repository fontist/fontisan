# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/description/broken_links` check.
      #
      # Fontspector applies this check to DESC side-car files in a
      # collection; the per-font audit has no such file context, so it skips
      # (emits no issues).
      class GooglefontsDescriptionBrokenLinksCheck < ContextSkippedCheck
        def self.code
          :"googlefonts/description/broken_links"
        end
      end
    end
  end
end
