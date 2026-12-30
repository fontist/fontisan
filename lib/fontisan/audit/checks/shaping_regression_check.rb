# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Shaping test suites are configured in Fontspector's configuration file
      # (`shaping.test_directory`); the per-font fontisan audit has no shaping
      # test configuration, so Fontspector skips this check and no issues are
      # reported.
      #
      # Port of Fontspector's `shaping/regression` check.
      class ShapingRegressionCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"shaping/regression"
        end
      end
    end
  end
end
