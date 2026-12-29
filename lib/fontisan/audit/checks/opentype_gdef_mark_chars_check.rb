# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Mark characters should be in the GDEF mark glyph class.
      #
      # Port of Fontspector's `opentype/GDEF_mark_chars` check.
      class OpentypeGdefMarkCharsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("GDEF")

          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          return [] unless cmap

          mappings = cmap.unicode_mappings
          classes = GdefClasses.glyph_classes(font)
          marks = mappings.keys.sort.select do |cp|
            UnicodeCategories.mark?(cp) &&
              classes.fetch(mappings[cp], 0) != 3
          end
          return [] if marks.empty?

          bullets = marks.map do |cp|
            "* U+%<cp>04X (%<name>s)" % { cp: cp, name: GlyphNames.name(font, mappings[cp]) }
          end.join("\n")
          [issue(severity: :warning,
                 message: "The following mark characters should be in the " \
                          "GDEF mark glyph class:\n\n#{bullets}",
                 location: "GDEF.glyphClassDef")]
        end

        def self.code
          :"opentype/GDEF_mark_chars"
        end
      end
    end
  end
end
