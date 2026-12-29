# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Legacy accents must have positive width and must not be in the GDEF
      # mark glyph class.
      #
      # Port of Fontspector's `legacy_accents` check.
      class UniversalLegacyAccentsCheck < Check
        LEGACY_ACCENTS = [
          0x00A8, 0x02D9, 0x0060, 0x00B4, 0x02DD, 0x02C6, 0x02C7, 0x02D8,
          0x02DA, 0x02DC, 0x00AF, 0x00B8, 0x02DB
        ].freeze
        MARK_CLASS = 3

        def self.call(font)
          hmtx = font.table("hmtx")
          hhea = font.table("hhea")
          maxp = font.table("maxp")
          return [] unless hmtx && hhea && maxp

          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          cmap = font.table("cmap")
          return [] unless cmap

          mappings = cmap.unicode_mappings
          classes = GdefClasses.glyph_classes(font)
          issues = []
          LEGACY_ACCENTS.each do |codepoint|
            gid = mappings[codepoint]
            next unless gid

            glyph_name = GlyphNames.name(font, gid)
            metric = hmtx.metric_for(gid)
            width = metric ? metric[:advance_width].to_i : 0
            if width.zero?
              issues << issue(
                severity: :error,
                message: "Width of legacy accent \"#{glyph_name}\" is zero; " \
                         "should be positive",
                location: "hmtx.advanceWidth",
              )
            end
            next unless classes.fetch(gid, 0) == MARK_CLASS

            issues << issue(
              severity: :error,
              message: "Legacy accent \"#{glyph_name}\" is defined in GDEF " \
                       "as a mark (class 3).",
              location: "GDEF.glyphClassDef",
            )
          end
          issues
        end

        def self.code
          :legacy_accents
        end
      end
    end
  end
end
