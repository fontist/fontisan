# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name ID 10 (Description) entries should not exceed 200 characters.
      #
      # Port of Fontspector's `googlefonts/name/description_max_length` check.
      class GooglefontsNameDescriptionMaxLengthCheck < Check
        DESCRIPTION_ID = 10
        MAX_LENGTH = 200

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          too_long = name.name_records.any? do |rec|
            rec.name_id == DESCRIPTION_ID && rec.string &&
              rec.string.bytesize > MAX_LENGTH
          end
          return [] unless too_long

          [issue(
            severity: :warning,
            message: "A few name table entries with ID=10 " \
                     "(NameID.DESCRIPTION) are longer than 200 characters. " \
                     "Please check whether those entries are copyright notices " \
                     "mistakenly stored in the description string entries by a " \
                     "bug in an old FontLab version. If that's the case, then " \
                     "such copyright notices must be removed from these entries.",
            location: "name.nameID.10",
          )]
        end

        def self.code
          :"googlefonts/name/description_max_length"
        end
      end
    end
  end
end
