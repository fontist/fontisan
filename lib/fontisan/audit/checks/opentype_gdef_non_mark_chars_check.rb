# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Non-mark characters must not be in the GDEF mark glyph class.
      #
      # Port of Fontspector's `opentype/GDEF_non_mark_chars` check.
      class OpentypeGdefNonMarkCharsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("GDEF")

          classes = GdefClasses.glyph_classes(font)
          return [] if classes.empty?

          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          return [] unless cmap

          mappings = cmap.unicode_mappings
          in_mark = mappings.keys.filter_map do |cp|
            next if UnicodeCategories.mark?(cp)

            gid = mappings[cp]
            next unless gid.to_i <= 0xFFFF
            next unless classes.fetch(gid, 0) == 3

            [gid, cp]
          end.sort
          return [] if in_mark.empty?

          bullets = in_mark.map do |gid, cp|
            "* U+%<cp>04X (%<name>s)" % { cp: cp, name: GlyphNames.name(font, gid) }
          end.join("\n")
          [issue(severity: :warning,
                 message: "The following non-mark characters should not be " \
                          "in the GDEF mark glyph class:\n\n#{bullets}",
                 location: "GDEF.glyphClassDef")]
        end

        def self.code
          :"opentype/GDEF_non_mark_chars"
        end
      end
    end
  end
end
