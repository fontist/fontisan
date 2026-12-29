# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fontspector's `field_values` check is config-gated and skips without
      # a project configuration; the audit has none, so it reports no issues.
      class UniversalFieldValuesCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :field_values
        end
      end
    end
  end
end
