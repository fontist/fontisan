# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Mandatory name table entries: family, subfamily, full, PS name,
      # designer and version.
      #
      # Port of Fontspector's `googlefonts/name/mandatory_entries` check.
      class GooglefontsNameMandatoryEntriesCheck < Check
        REQUIRED_NAME_IDS = [1, 2, 4, 6, 9, 5].freeze
        NAME_ID_NAMES = {
          1 => "FAMILY_NAME",
          2 => "SUBFAMILY_NAME",
          4 => "FULL_NAME",
          6 => "POSTSCRIPT_NAME",
          9 => "DESIGNER",
          5 => "VERSION_STRING",
        }.freeze

        def self.call(font)
          name = font.has_table?("name") ? font.table("name") : nil
          name&.decode_all_strings
          records = name ? name.name_records : []
          issues = []
          REQUIRED_NAME_IDS.each do |name_id|
            strings = records.filter_map do |rec|
              rec.string if rec.name_id == name_id
            end
            next unless strings.empty? || strings.any?(&:empty?)

            issues << issue(
              severity: :error,
              message: "Font lacks entry with nameId=#{name_id} " \
                       "(#{NAME_ID_NAMES[name_id]})",
              location: "name.nameID.#{name_id}",
            )
          end
          issues
        end

        def self.code
          :"googlefonts/name/mandatory_entries"
        end
      end
    end
  end
end
