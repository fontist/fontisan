# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2 achVendID compared against a project configuration value. The
      # audit has no per-project configuration, so the check skips (no
      # configuration => Fontspector skips too).
      #
      # Port of Fontspector's `opentype/vendor_id` check.
      class OpentypeVendorIdCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"opentype/vendor_id"
        end
      end
    end
  end
end
