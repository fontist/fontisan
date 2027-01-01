# frozen_string_literal: true

module Fontisan
  module Face
    # Face name facts: typographic family/style, legacy (RIBBI) names, WWS
    # names, localized aliases, and the style name helpers.
    #
    # Mirrors DesignCraft `crates/fonts/src/fontdb/names.rs` and fontisan-rs
    # `sfnt::names` (commit f141dd47 / #81): same name record ranking, caps,
    # alias order and legacy family-split rule.
    module Names
      # A face's name facts.
      Info = Struct.new(
        :family, :style, :legacy_family, :legacy_style, :legacy_family_split,
        :wws_family, :wws_style, :family_aliases, :style_aliases,
        :full_name, :postscript_name,
        keyword_init: true
      ) do
        def legacy_family_split?
          legacy_family_split
        end

        # The WWS family and style names, when they differ from the
        # typographic ones.
        def wws
          wws_family ? [wws_family, wws_style] : nil
        end
      end

      module_function

      # The face's name facts, or nil when it has no readable family name.
      #
      # @param font [Fontisan::SfntFont] loaded font face
      # @return [Info, nil]
      def read(font)
        name = NameTable.table(font)
        return nil unless name

        family = NameTable.best(name, [NameTable::TYPOGRAPHIC_FAMILY, NameTable::FAMILY])
        return nil unless family

        style = NameTable.best(name, [NameTable::TYPOGRAPHIC_SUBFAMILY, NameTable::SUBFAMILY]) || "Regular"
        legacy_family_split = legacy_family_differs?(name)
        has_typographic_subfamily = !NameTable.english_or_first(name, NameTable::TYPOGRAPHIC_SUBFAMILY).nil?
        style_ids = if legacy_family_split && has_typographic_subfamily
                      [NameTable::TYPOGRAPHIC_SUBFAMILY]
                    else
                      [NameTable::TYPOGRAPHIC_SUBFAMILY, NameTable::SUBFAMILY]
                    end
        wws = wws_names(name, family, style)

        Info.new(
          family: family,
          style: style,
          legacy_family: NameTable.best(name, [NameTable::FAMILY]),
          legacy_style: NameTable.best(name, [NameTable::SUBFAMILY]),
          legacy_family_split: legacy_family_split,
          wws_family: wws && wws[0],
          wws_style: wws && wws[1],
          family_aliases: NameTable.aliases(name, [NameTable::TYPOGRAPHIC_FAMILY, NameTable::FAMILY]),
          style_aliases: NameTable.aliases(name, style_ids),
          full_name: NameTable.best(name, [NameTable::FULL_NAME]),
          postscript_name: NameTable.best(name, [NameTable::POSTSCRIPT_NAME]),
        )
      end

      # The WWS family and style names (IDs 21/22) when a WWS family exists
      # and differs from family/style (ASCII case-insensitive). A missing WWS
      # subfamily defaults to "Regular".
      #
      # @return [Array(String, String), nil]
      def wws_names(name, family, style)
        wws_family = NameTable.best(name, [NameTable::WWS_FAMILY])
        return nil unless wws_family

        wws_style = NameTable.best(name, [NameTable::WWS_SUBFAMILY]) || "Regular"
        return nil if wws_family.downcase(:ascii) == family.downcase(:ascii) &&
          wws_style.downcase(:ascii) == style.downcase(:ascii)

        [wws_family, wws_style]
      end

      # Whether the legacy family (ID 1) and typographic family (ID 16)
      # disagree in a language they share. A language present in both that
      # differs marks a split; a translation for a language the other family
      # name lacks never establishes one.
      #
      # @return [Boolean]
      def legacy_family_differs?(name)
        legacy = []
        seen = 0
        name.name_records.each do |record|
          next unless record.name_id.to_i == NameTable::FAMILY

          seen += 1
          break if seen > NameTable::MAX_RECORDS

          value = NameTable.decode(name, record)
          next if value.nil?

          value = NameTable.capped(value)
          next if value.strip.empty?

          legacy << [NameTable.bcp47(record.platform_id, record.language_id), value]
        end

        seen = 0
        name.name_records.each do |record|
          next unless record.name_id.to_i == NameTable::TYPOGRAPHIC_FAMILY

          seen += 1
          break if seen > NameTable::MAX_RECORDS

          value = NameTable.decode(name, record)
          next if value.nil?

          value = NameTable.capped(value)
          next if value.strip.empty?

          language = NameTable.bcp47(record.platform_id, record.language_id)
          comparable = legacy.select { |lang, _| lang == language }
          next if comparable.empty?

          return true unless comparable.any? { |_, legacy_value| value.downcase(:ascii) == legacy_value.downcase(:ascii) }
        end
        false
      end

      # Normalise a style name for comparison: alphanumeric characters only,
      # lowercased ("Semi Bold" and "semibold" both become "semibold").
      #
      # @param style [String]
      # @return [String]
      def norm(style)
        style.chars.select { |c| c.match?(/[[:alnum:]]/) }.map(&:downcase).join
      end

      # The named style part of a style with axis settings
      # ("Bold {wght:650}" -> "Bold").
      #
      # @param style [String]
      # @return [String]
      def base_style(style)
        style.split("{", 2).first.to_s.strip
      end

      # Do two style names name the same face? Spacing, punctuation and case
      # do not count.
      #
      # @return [Boolean]
      def same_style?(a, b)
        norm(a) == norm(b)
      end

      # Weight implied by a style name (400 when the name says nothing).
      #
      # @param style [String]
      # @return [Integer]
      def style_weight(style)
        s = norm(style)
        table = [
          ["extralight", 200], ["ultralight", 200],
          ["semibold", 600], ["demibold", 600],
          ["extrabold", 800], ["ultrabold", 800],
          ["hairline", 100], ["thin", 100], ["light", 300],
          ["medium", 500], ["bold", 700],
          ["black", 900], ["heavy", 900]
        ]
        entry = table.find { |(key, _)| s.include?(key) }
        entry ? entry[1] : 400
      end

      # Does the style name say italic or oblique?
      #
      # @param style [String]
      # @return [Boolean]
      def style_italic?(style)
        s = norm(style)
        s.include?("italic") || s.include?("oblique") || s == "it"
      end
    end
  end
end
