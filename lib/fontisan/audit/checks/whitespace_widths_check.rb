# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Space and no-break space must have the same advance width; text
      # engines substitute NBSP for SPACE in several contexts, so differing
      # widths break text composition.
      #
      # Port of Fontspector's `whitespace_widths` check.
      class WhitespaceWidthsCheck < Check
        SPACE = 0x0020
        NBSP = 0x00A0

        def self.call(font)
          cmap = font.table("cmap")
          hmtx = font.table("hmtx")
          hhea = font.table("hhea")
          maxp = font.table("maxp")
          return [] unless cmap && hmtx && hhea && maxp

          mappings = cmap.unicode_mappings
          space = mappings[SPACE]
          nbsp = mappings[NBSP]
          return [] unless space && nbsp

          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          space_width = advance_width(hmtx, space)
          nbsp_width = advance_width(hmtx, nbsp)
          return [] if space_width == nbsp_width

          [issue(severity: :error,
                 message: "The space glyph is #{space_width} font units wide, " \
                          "non-breaking space is #{nbsp_width} font units wide; " \
                          "both should be positive and the same.",
                 location: "hmtx.advanceWidth")]
        end

        def self.advance_width(hmtx, glyph_id)
          metric = hmtx.metric_for(glyph_id)
          metric ? metric[:advance_width].to_i : 0
        end
        private_class_method :advance_width

        def self.code
          :whitespace_widths
        end
      end
    end
  end
end
