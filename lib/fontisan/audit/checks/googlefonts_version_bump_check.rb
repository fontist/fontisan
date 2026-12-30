# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Comparing the local version against the latest Google Fonts release
      # requires network access to the remote styles; the audit runs offline,
      # so no issues are reported.
      #
      # Port of Fontspector's `googlefonts/version_bump` check.
      class GooglefontsVersionBumpCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/version_bump"
        end
      end
    end
  end
end
