# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The OS/2 OBLIQUE fsSelection bit (bit 9) must not be set.
      #
      # Port of Fontspector's `googlefonts/no_oblique_bit` check.
      class GooglefontsNoObliqueBitCheck < Check
        OBLIQUE = 0x0200

        def self.call(font)
          os2 = font.table("OS/2")
          return [] unless os2
          return [] if (os2.fs_selection.to_i & OBLIQUE).zero?

          [issue(
            severity: :error,
            message: "The OS/2 fsSelection OBLIQUE bit (bit 9) is set. Google " \
                     "Fonts does not want this bit enabled. Oblique styles " \
                     "should use the Italic bit instead.",
            location: "OS/2.fsSelection",
          )]
        end

        def self.code
          :"googlefonts/no_oblique_bit"
        end
      end
    end
  end
end
