# frozen_string_literal: true

module Fontisan
  module Audit
    # The audit's glyph name lookup: the post table's name list, with
    # `glyph<id>` for unnamed glyphs (the convention shared with the native
    # tiers' `glyph_name` helper).
    module GlyphNames
      module_function

      def name(font, gid)
        post = font.has_table?("post") ? font.table("post") : nil
        return "glyph#{gid}" unless post

        names = post.glyph_names
        value = names && names[gid]
        value && !value.empty? ? value.to_s : "glyph#{gid}"
      rescue StandardError
        "glyph#{gid}"
      end
    end
  end
end
