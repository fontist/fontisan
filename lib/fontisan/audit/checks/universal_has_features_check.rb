# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fontspector's `has_features` check is config-gated and skips without
      # a project configuration; the audit has none, so it reports no issues.
      class UniversalHasFeaturesCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :has_features
        end
      end
    end
  end
end
