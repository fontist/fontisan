# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # TrueType-hinted fonts should enable smart dropout control in the
      # 'prep' table: PUSHW 0x01FF / SCANCTRL / PUSHB 0x04 / SCANTYPE.
      #
      # Port of Fontspector's `smart_dropout` check.
      class SmartDropoutCheck < Check
        INSTRUCTIONS = [0xB8, 0x01, 0xFF, 0x85, 0xB0, 0x04, 0x8D].freeze

        def self.call(font)
          return [] unless font.has_table?("glyf")
          return [] unless font.has_table?("prep")
          return [] if font.has_table?("TSI5")

          prep = font.table_data("prep")
          return [] if prep.to_s.b.include?(INSTRUCTIONS.pack("C*"))

          [issue(severity: :error,
                 message: "The 'prep' table does not contain TrueType " \
                          "instructions enabling smart dropout control. To fix, " \
                          "export the font with autohinting enabled, or run " \
                          "ttfautohint on the font, or run the `gftools " \
                          "fix-nonhinting` script.",
                 location: "prep")]
        end

        def self.code
          :smart_dropout
        end
      end
    end
  end
end
