# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fontspector's `fontdata_namecheck` check queries namecheck.fontdata.com
      # over the network and skips when network access is disabled; the audit
      # is offline, so it reports no issues.
      class UniversalFontdataNamecheckCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :fontdata_namecheck
        end
      end
    end
  end
end
