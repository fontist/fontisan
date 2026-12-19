# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # For italic fonts, name IDs 1, 2, 16 and 17 must conform to the
      # Italic style (no "Italic" in family names; subfamily R/I/B/BI;
      # typographic subfamily ends with "Italic").
      #
      # Port of Fontspector's `name/italic_names` check.
      class NameItalicNamesCheck < Check
        def self.call(font)
          return [] unless italic?(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          issues = []
          family = best_name(name, Tables::Name::FAMILY)
          if family.to_s.include?("Italic")
            issues << issue(severity: :error,
                            message: "Name ID 1 (Family Name) must not contain " \
                                     "'Italic'.",
                            location: "name.nameID.1")
          end
          subfamily = best_name(name, Tables::Name::SUBFAMILY)
          if subfamily && !["Italic", "Bold Italic"].include?(subfamily)
            issues << issue(severity: :error,
                            message: "Name ID 2 (Subfamily Name) does not conform " \
                                     "to specs. Only R/I/B/BI are allowed, found " \
                                     "#{subfamily}",
                            location: "name.nameID.2")
          end
          typo_family = best_name(name, Tables::Name::PREFERRED_FAMILY)
          if typo_family.to_s.include?("Italic")
            issues << issue(severity: :error,
                            message: "Name ID 16 (Typographic Family Name) must " \
                                     "not contain 'Italic'.",
                            location: "name.nameID.16")
          end
          typo_subfamily = best_name(name, Tables::Name::PREFERRED_SUBFAMILY)
          if typo_subfamily && !typo_subfamily.end_with?("Italic")
            issues << issue(severity: :error,
                            message: "Name ID 17 (Typographic Subfamily Name) " \
                                     "must contain 'Italic'.",
                            location: "name.nameID.17")
          end
          issues
        end

        def self.best_name(name, name_id)
          value = name.english_name(name_id)
          return value unless value.nil? || value.empty?

          record = name.name_records.find { |r| r.name_id == name_id && r.string }
          record&.string
        end
        private_class_method :best_name

        def self.italic?(font)
          os2 = font.table("OS/2")
          return true if os2 && (os2.fs_selection.to_i & 0x0001) != 0

          head = font.table("head")
          return true if head && (head.mac_style.to_i & 0x0002) != 0

          name = font.table("name")
          sub = name ? name.english_name(Tables::Name::SUBFAMILY).to_s : ""
          sub.include?("Italic") || sub.include?("Oblique")
        rescue StandardError
          false
        end
        private_class_method :italic?

        def self.code
          :"name/italic_names"
        end
      end
    end
  end
end
