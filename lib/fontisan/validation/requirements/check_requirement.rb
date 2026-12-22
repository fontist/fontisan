# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # `check`: run the audit check registered under `check` (the audit
      # checks and the Fontspector check codes share one namespace). The check
      # emits its own issues and severities.
      class CheckRequirement < Requirement
        attribute :check, :string

        yaml do
          map "id", to: :id
          map "type", to: :type
          map "description", to: :description
          map "severity", to: :severity
          map "check", to: :check
        end

        def evaluate(font)
          klass = Audit::CheckRegistry.check_for(check)
          raise ArgumentError, "unknown check `#{check}`" if klass.nil?

          klass.call(font)
        end
      end
    end
  end
end
