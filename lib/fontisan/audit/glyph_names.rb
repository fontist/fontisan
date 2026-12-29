# frozen_string_literal: true

module Fontisan
  module Audit
    # The audit's glyph name lookup, following skrifa's GlyphNames: the post
    # table's names, then the CFF charset, then `glyph<id>` for unnamed glyphs
    # (the convention shared with the native tiers' `glyph_name` helper).
    module GlyphNames
      # The names of one font. Built once per font where a check walks every
      # glyph (the CFF charset parse is O(glyphs)).
      class Table
        attr_reader :source, :named_gids

        def initialize(font)
          @num_glyphs = maxp_num_glyphs(font)
          @source = :synthesized
          @named_gids = []
          @names = []
          post = load_post(font)
          if post && post_num_names(post).positive?
            @source = :post
            build_post(post)
          elsif (names = cff_names(font))
            @source = :cff
            @names = names
            @named_gids = names.each_index.reject { |gid| names[gid].nil? }
          end
        end

        # The glyph name, or nil for an unnamed glyph when +synthesize+ is
        # false; otherwise `glyph<id>`.
        def name(gid, synthesize: true)
          gid = gid.to_i
          if gid >= @num_glyphs
            return synthesize ? synthesized(gid) : nil
          end

          value = @names[gid]
          return value if value && !value.empty?

          synthesize ? synthesized(gid) : nil
        end

        # The non-synthesized name of the glyph mapped to +codepoint+.
        def name_for_codepoint(cmap, codepoint, synthesize: false)
          return nil unless cmap

          gid = cmap.unicode_mappings[codepoint]
          return nil unless gid

          name(gid, synthesize: synthesize)
        end

        private

        def synthesized(gid)
          "glyph#{gid}"
        end

        def maxp_num_glyphs(font)
          maxp = begin
            font.has_table?("maxp") ? font.table("maxp") : nil
          rescue StandardError
            nil
          end
          maxp ? maxp.num_glyphs.to_i : 0
        end

        def load_post(font)
          return nil unless font.has_table?("post")

          font.table("post")
        rescue StandardError
          nil
        end

        def post_num_names(post)
          raw = post.version_raw.to_i & 0xFFFFFFFF
          return 258 if raw == 0x00010000
          return post.num_glyphs_v2.to_i if raw == 0x00020000

          0
        end

        def build_post(post)
          names = Array(post.glyph_names)
          @names = Array.new(names.length) do |gid|
            value = names[gid]
            normalize_post_name(value)
          end
          @named_gids = (0...@names.length).to_a
        end

        # skrifa's post names are ASCII Pascal strings, truncated to 63 bytes.
        def normalize_post_name(value)
          return nil if value.nil?

          text = value.to_s
          return nil unless text.ascii_only?
          return nil if text.empty?

          truncate_63(text)
        end

        def raw_string(value)
          return nil if value.nil?

          truncate_63(value.to_s)
        end

        def truncate_63(text)
          bytes = text.byteslice(0, 63) || +""
          bytes = bytes.dup.force_encoding(Encoding::UTF_8)
          bytes.valid_encoding? ? bytes : nil
        end

        # The CFF charset glyph names, one entry per glyph, or nil when the
        # font has no usable non-CID CFF charset.
        def cff_names(font)
          return nil unless font.has_table?("CFF ")

          cff = begin
            font.table("CFF ")
          rescue StandardError
            nil
          end
          return nil unless cff
          return nil if cff.respond_to?(:cff?) && !cff.cff?

          top = begin
            cff.top_dict(0)
          rescue StandardError
            nil
          end
          return nil unless top
          return nil if top.cid_font?
          return nil unless top.has_key?(:charset) && top.has_key?(:charstrings)

          count = begin
            cff.glyph_count(0)
          rescue StandardError
            nil
          end
          return nil unless count

          charset = begin
            cff.charset(0)
          rescue StandardError
            nil
          end
          return nil unless charset

          Array.new(count) do |gid|
            raw_string(charset.glyph_name(gid))
          end
        end
      end

      module_function

      def table(font)
        Table.new(font)
      end

      # The name of +gid+, synthesizing `glyph<id>` when unnamed. The post
      # fast path avoids rebuilding the name table for a glyph walk.
      def name(font, gid)
        gid = gid.to_i
        post = begin
          font.has_table?("post") ? font.table("post") : nil
        rescue StandardError
          nil
        end
        return Table.new(font).name(gid) unless post

        raw = post.version_raw.to_i & 0xFFFFFFFF
        count = if raw == 0x00010000
                  258
                elsif raw == 0x00020000
                  post.num_glyphs_v2.to_i
                else
                  0
                end
        return Table.new(font).name(gid) if count.zero?

        maxp = begin
          font.has_table?("maxp") ? font.table("maxp") : nil
        rescue StandardError
          nil
        end
        return "glyph#{gid}" if maxp.nil? || gid >= maxp.num_glyphs.to_i

        value = Array(post.glyph_names)[gid]
        return "glyph#{gid}" if value.nil? || value.empty?
        return "glyph#{gid}" unless value.to_s.ascii_only?

        bytes = value.to_s.byteslice(0, 63).dup.force_encoding(Encoding::UTF_8)
        bytes.valid_encoding? ? bytes : "glyph#{gid}"
      end
    end
  end
end
