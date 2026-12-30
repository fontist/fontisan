# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Malformed fonts can crash a rasterizer.
      #
      # Best-effort port of Fontspector's `freetype_rasterizer` check without a
      # FreeType dependency: the font's outline table is parsed and the glyph
      # mapped from U+2705 (or glyph 0 when the font maps no such character) is
      # decoded to points/charstring operations. Any parse failure is reported
      # as an error with the parser's message; successful decoding emits no
      # issues.
      class FreetypeRasterizerCheck < Check
        CHECK_CODEPOINT = 0x2705

        def self.call(font)
          location = outline_location(font)
          return [] if location.nil?

          decode_glyph(font, glyph_for_check_codepoint(font))
          []
        rescue StandardError => e
          [issue(severity: :error, message: e.message,
                 location: location || "glyf")]
        end

        def self.outline_location(font)
          if font.has_table?("glyf") && font.has_table?("loca")
            "glyf"
          elsif font.has_table?("CFF ")
            "CFF "
          elsif font.has_table?("CFF2")
            "CFF2"
          end
        end

        def self.glyph_for_check_codepoint(font)
          return 0 unless font.has_table?("cmap")

          cmap = font.table("cmap")
          mappings = cmap&.unicode_mappings
          return 0 unless mappings

          mappings[CHECK_CODEPOINT] || 0
        rescue StandardError
          0
        end

        def self.decode_glyph(font, gid)
          if font.has_table?("glyf") && font.has_table?("loca")
            GlyphAccessor.new(font).glyph_for_id(gid)
            OutlineExtractor.new(font).extract(gid)
          elsif font.has_table?("CFF ")
            charstring_path(font.table("CFF "), gid)
          elsif font.has_table?("CFF2")
            charstring_path(font.table("CFF2"), gid)
          end
        end

        def self.charstring_path(table, gid)
          charstring = table.charstring_for_glyph(gid)
          charstring&.path
        end

        def self.code
          :freetype_rasterizer
        end
      end
    end
  end
end
