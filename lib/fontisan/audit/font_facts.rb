# frozen_string_literal: true

module Fontisan
  module Audit
    # Font-level facts shared by the audit checks: glyph ink, CJK coverage
    # and the English-or-first name lookup.
    module FontFacts
      # CJK codepoint ranges used to classify a font as CJK (more than 150
      # CJK codepoints).
      CJK_RANGES = [
        0x1100..0x11FF, 0x3040..0x309F, 0x30A0..0x30FF, 0x31F0..0x31FF,
        0x3100..0x312F, 0x31A0..0x31BF, 0x3130..0x318F, 0x3200..0x32FF,
        0x3300..0x33FF, 0xAC00..0xD7AF, 0x4E00..0x9FFF, 0x2E80..0x2EFF,
        0x2F00..0x2FDF, 0x2FF0..0x2FFF, 0x3400..0x4DBF, 0x20000..0x2A6DF,
        0x3190..0x319F, 0x31C0..0x31EF, 0xF900..0xFAFF, 0x2F800..0x2FA1F
      ].freeze

      module_function

      # Whether the glyph has any drawing operation (a contour with at least
      # two points, as the outline pens count ink).
      def glyph_has_ink?(font, gid, accessor = nil)
        accessor ||= GlyphAccessor.new(font)
        outline = accessor.outline_for_id(gid)
        return false unless outline

        outline.contours.any? { |contour| contour.size >= 2 }
      rescue StandardError
        false
      end

      # Whether the audit's outline extractor cannot draw this font's glyphs
      # (CFF2 or CID-keyed CFF): outline-based checks skip instead of treating
      # every glyph as empty.
      def unsupported_outlines?(font)
        return true if font.has_table?("CFF2")
        return false unless font.has_table?("CFF ")

        cff = font.table("CFF ")
        top = cff&.top_dict(0)
        top ? top.cid_font? : false
      rescue StandardError
        false
      end

      # Whether the font is a CJK font (more than 150 CJK codepoints).
      def cjk_font?(font)
        cmap = font.has_table?("cmap") ? font.table("cmap") : nil
        return false unless cmap

        cmap.unicode_mappings.keys.count { |cp| cjk_codepoint?(cp) } > 150
      rescue StandardError
        false
      end

      def cjk_codepoint?(cp)
        CJK_RANGES.any? { |range| range.cover?(cp) }
      end

      # All decoded strings of +name_id+ in name table record order.
      def name_strings(name, name_id)
        return [] unless name

        name.decode_all_strings
        name.name_records.filter_map do |rec|
          rec.string if rec.name_id == name_id
        end
      end

      # The best English family name: WWS family (21), typographic family
      # (16), then family name (1).
      def best_familyname(font)
        name = font.has_table?("name") ? font.table("name") : nil
        return nil unless name

        name.decode_all_strings
        records = name.name_records
        [21, 16, 1].each do |name_id|
          value = english_or_first(records.select { |r| r.name_id == name_id })
          return value if value
        end
        nil
      end

      # English-or-first name lookup: the Windows en-US record wins, then a
      # Mac en record, then a language-less record, then the first record.
      def english_or_first(records)
        best = nil
        best_rank = -1
        records.each_with_index do |rec, index|
          lang = language_of(rec)
          string = rec.string || ""
          return string if lang == :en_us

          rank = if lang == :en
                   2
                 elsif lang == :none
                   1
                 elsif index.zero?
                   0
                 end
          next if rank.nil?
          next unless rank > best_rank

          best_rank = rank
          best = string
        end
        best
      end

      def language_of(rec)
        lang = rec.language_id.to_i
        return :other if lang >= 0x8000

        case rec.platform_id
        when 3
          return :en_us if lang == 0x0409
          return :none if lang < 0x0401

          :other
        when 1
          return :none if lang > 151
          return :en if lang.zero?

          :other
        else
          :none
        end
      end
    end
  end
end
