# frozen_string_literal: true

module Fontisan
  module Audit
    # Fontspector's style and name-table helpers, adapted to the per-font
    # audit (Fontspector derives the style from the filename; the audit uses
    # the font's subfamily name and style bits instead).
    module FontStyle
      STATIC_STYLE_NAMES = [
        "Thin", "ExtraLight", "Light", "Regular", "Medium", "SemiBold",
        "Bold", "ExtraBold", "Black", "Thin Italic", "ExtraLight Italic",
        "Light Italic", "Italic", "Medium Italic", "SemiBold Italic",
        "Bold Italic", "ExtraBold Italic", "Black Italic"
      ].freeze
      STATIC_STYLE_COMPACT = STATIC_STYLE_NAMES.map { |name| name.delete(" ") }.freeze

      module_function

      def table(font, tag)
        return nil unless font.has_table?(tag)

        font.table(tag)
      rescue StandardError
        nil
      end

      def name_table(font)
        table(font, "name")
      end

      def name_records(font, name_id)
        name = name_table(font)
        return [] unless name

        name.decode_all_strings
        name.name_records.select { |rec| rec.name_id.to_i == name_id }
      end

      # All decoded strings of +name_id+, in name record order.
      def name_strings(font, name_id)
        name_records(font, name_id).filter_map(&:string)
      end

      # The first decoded string of +name_id+ (skrifa's
      # `localized_strings(id).next()`).
      def first_name_string(font, name_id)
        name_strings(font, name_id).first
      end

      # Skrifa's `english_or_first` over the records of one name ID, ranked
      # en-US, en, no-language, first record.
      def english_or_first_string(font, name_id)
        records = name_records(font, name_id)
        best = nil
        best_rank = -1
        records.each_with_index do |rec, index|
          string = rec.string
          next if string.nil?

          platform = rec.platform_id.to_i
          language = rec.language_id.to_i
          return string if platform == 3 && language == 0x0409

          rank = language_rank(platform, language, index.zero?)
          next if rank.nil?

          next unless rank > best_rank

          best_rank = rank
          best = string
        end
        best
      end

      # Rank of a non-en-US name record under skrifa's heuristic, or nil when
      # the record's language is known but not English (and not first).
      def language_rank(platform, language, first)
        if platform == 1 && language <= 151
          return 2 if language.zero?

          return first ? 0 : nil
        elsif platform == 3 && language >= 0x0401
          return 2 if language == 0x0409

          return first ? 0 : nil
        end
        1
      end

      def best_name(font, name_ids)
        name_ids.each do |name_id|
          value = english_or_first_string(font, name_id)
          return value unless value.nil?
        end
        nil
      end

      def best_familyname(font)
        best_name(font, [21, 16, 1])
      end

      def best_subfamilyname(font)
        best_name(font, [22, 17, 2])
      end

      def italic?(font)
        os2 = table(font, "OS/2")
        return nil unless os2
        return true if (os2.fs_selection.to_i & 0x0001) != 0

        head = table(font, "head")
        return nil unless head
        return true if (head.mac_style.to_i & 0x0002) != 0

        return true if name_strings(font, 4).any? { |s| s.downcase.include?("italic") }

        post = table(font, "post")
        return nil unless post

        post.italic_angle.to_f != 0.0
      rescue StandardError
        nil
      end

      def bold?(font)
        os2 = table(font, "OS/2")
        return nil unless os2
        return true if (os2.fs_selection.to_i & 0x0020) != 0
        return true if os2.us_weight_class.to_i == 700

        head = table(font, "head")
        return nil unless head
        return true if (head.mac_style.to_i & 0x0001) != 0

        subfamily = name_strings(font, 2)
        if subfamily.any? { |s| %w[bold].include?(s.downcase) || s.downcase == "bold italic" }
          return true
        end
        return true if name_strings(font, 4).any? do |s|
          s.split.any? { |token| token.downcase == "bold" }
        end

        false
      rescue StandardError
        nil
      end

      # The font's style: a variable font is Bold when its wght default is 700,
      # otherwise Italic/Regular by the font's italic bits; a static font uses
      # its subfamily name when it names a known static style and falls back
      # to the bold/italic bits. Nil when the tables cannot be read.
      def style(font)
        fvar = table(font, "fvar")
        if fvar
          italic = italic?(font) == true
          wght = fvar.axes.find { |axis| axis.axis_tag.to_s == "wght" }
          # rubocop:disable-next Lint/FloatComparison
          if wght && FontspectorUtil.f32(wght.default_value) == 700.0
            return italic ? "BoldItalic" : "Bold"
          end

          return italic ? "Italic" : "Regular"
        end

        subfamily = best_subfamilyname(font)
        if subfamily
          part = subfamily.delete(" ")
          return part if STATIC_STYLE_COMPACT.include?(part)
        end

        bold = bold?(font)
        italic = italic?(font)
        return nil if bold.nil? || italic.nil?

        if bold
          italic ? "BoldItalic" : "Bold"
        else
          italic ? "Italic" : "Regular"
        end
      end
    end
  end
end
