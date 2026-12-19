# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # COLR v0 fonts need an empty glyph on GID 1 (right after .notdef)
      # as a workaround for a Windows 10 rendering bug.
      #
      # Port of Fontspector's `empty_glyph_on_gid1_for_colrv0` check.
      class EmptyGlyphOnGid1ForColrV0Check < Check
        def self.call(font)
          return [] unless font.has_table?("COLR")

          colr = font.table("COLR")
          return [] unless colr.respond_to?(:version) && colr.version.to_i.zero?

          outline = GlyphAccessor.new(font).outline_for_id(1)
          return [] unless outline && !outline.contours.empty?

          [issue(severity: :error,
                 message: "This is a COLR font. As a workaround for a rendering " \
                          "bug in Windows 10, it needs an empty glyph to be in " \
                          "GID 1. To fix this, please reorder the glyphs so that " \
                          "a glyph with no contours is on GID 1 right after the " \
                          "`.notdef` glyph. This could be the space glyph.",
                 location: "glyph.1")]
        rescue StandardError
          []
        end

        def self.code
          :empty_glyph_on_gid1_for_colrv0
        end
      end
    end
  end
end
