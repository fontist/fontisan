# frozen_string_literal: true

module Fontisan
  module Face
    # Character coverage: which characters a face maps to a real glyph, the
    # glyph for a character, and the character that draws a glyph.
    #
    # Mirrors DesignCraft `crates/fonts/src/fontdb/face.rs` (`glyph_for`,
    # `covers`, `chars`, `char_for_glyph`, `is_placeholder`). Mappings come
    # from the best Unicode cmap subtable (format 12 preferred over format 4),
    # matching the engine's `Font::glyph_for` and `Font::coverage_ranges`.
    module Coverage
      module_function

      # Does the face map +char+ to a real glyph?
      #
      # @param font [Fontisan::SfntFont]
      # @param char [String, Integer] a character or codepoint
      # @return [Boolean]
      def covers?(font, char)
        return false if placeholder?(font)

        gid = glyph_for(font, char)
        !gid.zero?
      end

      # Glyph id for +char+ (0 = .notdef).
      #
      # @return [Integer]
      def glyph_for(font, char)
        cp = codepoint(char)
        mappings = mappings(font)
        gid = mappings[cp]
        gid ? gid.to_i : 0
      end

      # Every mapped character and its glyph id, sorted by code point.
      #
      # @return [Array<Array(String, Integer)>] [[char, gid], ...]
      def chars(font)
        seen = {}
        mappings(font).each do |cp, gid|
          next if gid.to_i.zero?
          next if cp.negative? || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)

          seen[cp] = gid.to_i
        end
        seen.keys.sort.map { |cp| [cp.chr(Encoding::UTF_8), seen[cp]] }
      end

      # A character that draws glyph +gid+: the lowest the `cmap` lists for it,
      # leaving out control characters and the soft hyphen. nil when no such
      # character reaches it.
      #
      # @return [String, nil]
      def char_for_glyph(font, gid)
        return nil if gid.zero? || placeholder?(font)

        candidates = []
        mappings(font).each do |cp, mapped|
          next unless mapped.to_i == gid
          next unless cp >= 0x20 && cp <= 0x10FFFF
          next if cp >= 0x7F && cp <= 0x9F
          next if cp == 0xAD || (cp >= 0xD800 && cp <= 0xDFFF)

          candidates << cp
        end
        cp = candidates.min
        cp&.chr(Encoding::UTF_8)
      end

      # Number of mapped codepoints (non-.notdef).
      #
      # @return [Integer]
      def codepoint_count(font)
        mappings(font).count { |cp, gid| gid.to_i != 0 && cp >= 0 && cp <= 0x10FFFF }
      end

      # Sorted inclusive codepoint ranges the face maps, adjacent codepoints
      # merged (the engine's `Font::coverage_ranges`).
      #
      # @return [Array<Array(Integer, Integer)>] [[start, end], ...]
      def ranges(font)
        mapped = mappings(font).select do |cp, gid|
          gid.to_i != 0 && cp >= 0 && cp <= 0x10FFFF
        end
        merged = []
        mapped.each_key.sort.each do |cp|
          if merged.last && merged.last[1] + 1 == cp
            merged.last[1] = cp
          else
            merged << [cp, cp]
          end
        end
        merged
      end

      # System placeholder fonts (LastResort) draw generic boxes rather than
      # the requested character.
      #
      # @return [Boolean]
      def placeholder?(font)
        names = Names.read(font)
        family = names ? names.family : ""
        Names.norm(family.sub(/\A\.+/, "")) == "lastresort"
      end

      # @api private
      def mappings(font)
        return {} unless font.has_table?("cmap")

        cmap = font.table("cmap")
        return {} unless cmap

        if cmap.respond_to?(:best_unicode_mappings)
          cmap.best_unicode_mappings || {}
        else
          cmap.unicode_mappings || {}
        end
      rescue StandardError
        {}
      end

      def codepoint(char)
        char.is_a?(Integer) ? char : char.to_s.ord
      end
    end
  end
end
