# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fontspector's `file_size` check is config-gated (`FATAL_SIZE` /
      # `FAIL_SIZE` / `WARN_SIZE`) and skips without it; the audit has no
      # project configuration, so it reports no issues.
      class UniversalFileSizeCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :file_size
        end
      end
    end
  end
end
