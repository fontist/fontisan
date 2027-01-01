# frozen_string_literal: true

module Fontisan
  module Face
    # Font menu groups: the script or CJK language a font is for and its family
    # name in that language, read from the font's own data.
    #
    # Mirrors DesignCraft `crates/fonts/src/group.rs` and fontisan-rs
    # `sfnt::group` (commit f141dd47 / #81). The menu label/sort policy stays in
    # fontist; this module owns only the per-face facts.
    module Group
      # The font menus' groups, in menu order (Western, Japanese, Simplified
      # Chinese, Traditional Chinese, Korean), as lowercase names in JSON.
      ALL = %w[western japanese chinese_simplified chinese_traditional korean].freeze

      # A face's menu group and, for a CJK group, its family name in that
      # language when it differs from the English one.
      Info = Struct.new(:group, :native, keyword_init: true) do
        def native_family
          native
        end
      end

      # Caps on what a (possibly damaged) font can make classification read.
      MAX_TAGS = 64
      MAX_RECORDS = 512
      FAMILY_IDS = [16, 1].freeze

      module_function

      # The group of a Windows (platform 3) or Macintosh (platform 1) language
      # id, or nil when it names no CJK language.
      #
      # @return [String, nil]
      def group_of_language(platform, language)
        platform = platform.to_i
        language = language.to_i
        case [platform, language]
        when [3, 0x0411], [1, 11] then "japanese"
        when [3, 0x0804], [3, 0x1004], [1, 33] then "chinese_simplified"
        when [3, 0x0404], [3, 0x0C04], [3, 0x1404], [1, 19] then "chinese_traditional"
        when [3, 0x0412], [1, 23] then "korean"
        end
      end

      # The group of a `meta` script and language tag (`Jpan`, `ja`, `zh-Hant`,
      # `ko-Kore`, ...).
      #
      # @return [String, nil]
      def group_of_tag(tag)
        tag = tag.to_s.strip.downcase
        parts = tag.split(/[-_]/)
        has = ->(part) { parts.include?(part) }
        first = parts.first.to_s
        if has.call("jpan") || has.call("hira") || has.call("kana") || first == "ja"
          "japanese"
        elsif has.call("kore") || has.call("hang") || first == "ko"
          "korean"
        elsif has.call("hant") || (first == "zh" && (has.call("tw") || has.call("hk") || has.call("mo")))
          "chinese_traditional"
        elsif has.call("hans") || first == "zh"
          "chinese_simplified"
        end
      end

      # The first group in menu order among +found+.
      def first(found)
        found.min_by { |group| ALL.index(group) }
      end

      # The font's group and, for a CJK group, its family name in that
      # language (typographic family, else family) when it differs from
      # +family+.
      #
      # @param font [Fontisan::SfntFont]
      # @param family [String, nil] the face's typographic family; derived from
      #   the name table when nil
      # @return [Info]
      def classify(font, family = nil)
        if family.nil?
          names = Names.read(font)
          family = names ? names.family : ""
        end
        group = declared_group(font, family) || covered_group(font)
        native = native_family(font, group)
        native = nil if native == family
        Info.new(group: group, native: native)
      end

      # The group the font declares: its `meta` languages, then its `name`
      # table's languages, then its code pages (the strongest signal first).
      # A font that lists the code pages of several CJK languages is the one
      # +family+'s region tag names, else the first in menu order. nil when it
      # declares nothing at all.
      #
      # @return [String, nil]
      def declared_group(font, family)
        group = meta_group(font) || name_group(font)
        return group if group

        pages = code_page_groups(font)
        return nil if pages.nil?

        tagged = pages.length > 1 ? family_tag_group(family) : nil
        tagged = nil unless pages.include?(tagged)
        tagged || pages.first || "western"
      end

      # The group by what the font covers: kana is Japanese, Hangul Korean,
      # ideographs alone Simplified Chinese.
      #
      # @return [String]
      def covered_group(font)
        any = ->(chars) { chars.any? { |c| glyph_for(font, c) != 0 } }
        if any.call(["あ", "ア", "の"])
          "japanese"
        elsif any.call(["가", "한", "이"])
          "korean"
        elsif any.call(["一", "中", "人"])
          "chinese_simplified"
        else
          "western"
        end
      end

      # The CJK group the font's `meta` table names: `dlng` (the languages it
      # is designed for), else `slng` (the ones it supports).
      #
      # @return [String, nil]
      def meta_group(font)
        meta = raw_table(font, "meta")
        return nil unless meta && meta.bytesize >= 16

        count = u32(meta, 12)
        return nil if count.nil?

        tag_group = lambda do |want|
          [count, MAX_TAGS].min.times do |i|
            at = 16 + (i * 12)
            break if at + 12 > meta.bytesize

            next unless meta.byteslice(at, 4) == want

            offset = u32(meta, at + 4)
            length = u32(meta, at + 8)
            next if offset.nil? || length.nil? || offset + length > meta.bytesize

            text = meta.byteslice(offset, length).dup.force_encoding("UTF-8")
            next unless text.valid_encoding?

            groups = text.split(",").first(MAX_TAGS).filter_map { |t| group_of_tag(t) }
            return first(groups)
          end
          nil
        end
        tag_group.call("dlng") || tag_group.call("slng")
      end

      # The CJK group of the languages the font's `name` table names its family
      # in (style names don't count: fonts translate those into many
      # languages).
      #
      # @return [String, nil]
      def name_group(font)
        name = NameTable.table(font)
        return nil unless name

        groups = []
        name.name_records.first(MAX_RECORDS).each do |record|
          next unless FAMILY_IDS.include?(record.name_id.to_i)

          group = group_of_language(record.platform_id, record.language_id)
          groups << group if group
        end
        first(groups)
      end

      # The CJK groups of the OS/2 code page ranges the font lists, in menu
      # order: empty when it lists code pages but no CJK one, nil when it lists
      # none at all.
      #
      # @return [Array<String>, nil]
      def code_page_groups(font)
        os2 = raw_table(font, "OS/2")
        return nil unless os2
        return nil unless os2.bytesize >= 86 # code page ranges: OS/2 version >= 1

        version = u16(os2, 0)
        return nil if version.nil? || version < 1
        return nil if os2.bytesize < 86

        r1 = u32(os2, 78)
        r2 = u32(os2, 82)
        return nil if r1.nil?

        return nil if r1.zero? && r2.to_i.zero?

        bits = [[17, "japanese"], [18, "chinese_simplified"], [19, "korean"],
                [20, "chinese_traditional"], [21, "korean"]]
        groups = bits.filter_map { |bit, group| group if (r1 & (1 << bit)) != 0 }
        groups.sort_by { |g| ALL.index(g) }.uniq
      end

      # The CJK group a family name's region tag names, as the pan-CJK
      # families carry one per language ("Noto Sans CJK SC", "Source Han Serif
      # TC", "PingFang HK", "Hiragino Sans GB"): a whole word of the name, in
      # capitals.
      #
      # @return [String, nil]
      def family_tag_group(family)
        family.to_s.split(/[\s\-_]+/).find do |word|
          case word
          when "JP" then return "japanese"
          when "SC", "CN", "GB" then return "chinese_simplified"
          when "TC", "HK", "TW", "MO", "HC" then return "chinese_traditional"
          when "KR" then return "korean"
          end
        end
      end

      # The family name (ID 16, else 1) in +group+'s language, from records
      # whose text decodes.
      #
      # @return [String, nil]
      def native_family(font, group)
        return nil if group == "western"

        name = NameTable.table(font)
        return nil unless name

        FAMILY_IDS.each do |id|
          name.name_records.first(MAX_RECORDS).each do |record|
            next unless record.name_id.to_i == id
            next unless unicode_encoding?(record)
            next unless group_of_language(record.platform_id, record.language_id) == group

            value = NameTable.decode(name, record)
            next if value.nil?

            value = value[0, 256] || ""
            value = value.gsub(/\A[[:space:]]+|[[:space:]]+\z/, "")
            return value unless value.empty?
          end
        end
        nil
      end

      # Is a name record in a Unicode encoding (UTF-16BE)? Platform 0, or
      # Windows (platform 3) encodings 0, 1 and 10.
      def unicode_encoding?(record)
        platform = record.platform_id.to_i
        platform.zero? || (platform == 3 && [0, 1, 10].include?(record.encoding_id.to_i))
      end

      def glyph_for(font, char)
        cmap = font.has_table?("cmap") ? font.table("cmap") : nil
        return 0 unless cmap

        cmap.unicode_mappings[char.ord].to_i
      rescue StandardError
        0
      end

      # The raw bytes of +tag+, loading it first when the font is lazy: the
      # parsed table keeps the whole table data (`raw_data`).
      def raw_table(font, tag)
        return nil unless font.has_table?(tag)

        table = font.table(tag)
        return nil unless table

        data = if table.respond_to?(:raw_data) && table.raw_data
                 table.raw_data
               else
                 font.table_data(tag)
               end
        data.nil? || data.empty? ? nil : data.b
      rescue StandardError
        nil
      end

      def u16(data, offset)
        return nil if offset + 2 > data.bytesize

        data.byteslice(offset, 2).unpack1("n")
      end

      def u32(data, offset)
        return nil if offset + 4 > data.bytesize

        data.byteslice(offset, 4).unpack1("N")
      end
    end
  end
end
