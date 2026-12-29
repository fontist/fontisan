# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # U+2028 LINE SEPARATOR and U+2029 PARAGRAPH SEPARATOR should be mapped.
      #
      # Port of Fontspector's `googlefonts/separator_glyphs` check.
      class GooglefontsSeparatorGlyphsCheck < Check
        SEPARATOR_GLYPHS = [0x2028, 0x2029].freeze

        def self.call(font)
          cmap = font.table("cmap")
          return [] unless cmap

          mappings = cmap.unicode_mappings
          SEPARATOR_GLYPHS.filter_map do |codepoint|
            next if mappings.key?(codepoint)

            issue(
              severity: :warning,
              message: format("Missing separator glyph U+%X", codepoint),
              location: "cmap",
            )
          end
        end

        def self.code
          :"googlefonts/separator_glyphs"
        end
      end
    end
  end
end
