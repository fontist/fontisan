# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Arabic spacing symbols U+FBB2-U+FBC2 must not be in the GDEF mark
      # glyph class.
      #
      # Port of Fontspector's `arabic_spacing_symbols` check.
      class UniversalArabicSpacingSymbolsCheck < Check
        SYMBOLS = (0xFBB2..0xFBC2).freeze
        MARK_CLASS = 3

        def self.call(font)
          cmap = font.table("cmap")
          return [] unless cmap

          mappings = cmap.unicode_mappings
          classes = GdefClasses.glyph_classes(font)
          SYMBOLS.filter_map do |codepoint|
            gid = mappings[codepoint]
            next unless gid
            next unless classes.fetch(gid, 0) == MARK_CLASS

            issue(
              severity: :error,
              message: format("U+%04X is defined in GDEF as a mark (class 3).",
                              codepoint),
              location: "GDEF.glyphClassDef",
            )
          end
        end

        def self.code
          :arabic_spacing_symbols
        end
      end
    end
  end
end
