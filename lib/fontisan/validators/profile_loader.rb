# frozen_string_literal: true

module Fontisan
  module Validators
    # Compatibility shim for the retired Validators DSL.
    #
    # @deprecated Use `Fontisan::Validation::Runner.report(font, profile:)`.
    module ProfileLoader
      class << self
        # @param profile [Symbol, String] validation profile name
        # @return [ProfileValidator]
        def load(profile)
          ProfileValidator.new(profile)
        end
      end
    end

    # `#validate(font)` runs the unified profile and returns its
    # `Models::ValidationReport` (what the old DSL validators returned).
    class ProfileValidator
      def initialize(profile)
        @profile = profile
      end

      # @param font [Fontisan::SfntFont]
      # @return [Models::ValidationReport]
      def validate(font)
        Validation::Runner.report(font, profile: @profile)
      end
    end
  end
end
