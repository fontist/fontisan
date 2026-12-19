# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fonts should map the recommended whitespace characters: U+0020
      # SPACE and U+00A0 NO-BREAK SPACE.
      #
      # Port of Fontspector's `whitespace_glyphs` check.
      class WhitespaceGlyphsCheck < Check
        CODEPOINTS = [0x0020, 0x00A0].freeze

        def self.call(font)
          cmap = font.table("cmap")
          return [] unless cmap

          mappings = cmap.unicode_mappings
          CODEPOINTS.filter_map do |cp|
            next if mappings[cp]

            issue(severity: :error,
                  message: "Whitespace glyph missing for codepoint " \
                           "0x#{format('%04X', cp)}",
                  location: "cmap")
          end
        end

        def self.code
          :whitespace_glyphs
        end
      end
    end
  end
end
