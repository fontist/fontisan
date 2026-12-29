# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fontspector's `universal/required_name_ids` check is config-gated
      # (`required_name_ids` in fontspector.toml) and skips without it; the
      # audit has no project configuration, so it reports no issues.
      class UniversalRequiredNameIdsCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"universal/required_name_ids"
        end
      end
    end
  end
end
