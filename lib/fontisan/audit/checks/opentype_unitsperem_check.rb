# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # unitsPerEm must be between 16 and 16384; values that are not a power
      # of two (or 1000/2000) are suboptimal for legacy renderers.
      #
      # Port of Fontspector's `opentype/unitsperem` check.
      class OpentypeUnitsperemCheck < Check
        COMMON = [16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16_384,
                  1000, 2000].freeze

        def self.call(font)
          upem = font.table("head").units_per_em
          unless (16..16_384).cover?(upem)
            return [issue(severity: :error,
                          message: "unitsPerEm value must be a value between " \
                                   "16 and 16384. #{upem} is out of range",
                          location: "head.unitsPerEm")]
          end
          return [] if COMMON.include?(upem)

          [issue(severity: :warning,
                 message: "In order to optimize performance on some legacy " \
                          "renderers, the value of unitsPerEm at the head " \
                          "table should ideally be a power of 2 between 16 to " \
                          "16384. And values of 1000 and 2000 are also common " \
                          "and may be just fine as well. But we got #{upem} " \
                          "instead.",
                 location: "head.unitsPerEm")]
        end

        def self.code
          :"opentype/unitsperem"
        end
      end
    end
  end
end
