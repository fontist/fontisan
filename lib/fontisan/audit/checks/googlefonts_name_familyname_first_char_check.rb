# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Family names should not begin with a digit.
      #
      # Port of Fontspector's `googlefonts/name/familyname_first_char` check.
      class GooglefontsNameFamilynameFirstCharCheck < Check
        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          name.name_records.filter_map do |rec|
            next unless rec.name_id == 1

            value = rec.string
            next if value.nil? || value.empty?
            next unless value.match?(/\A[0-9]/)

            issue(severity: :error,
                  message: "Font family name '#{value}' begins with a digit!",
                  location: "name.nameID.1")
          end
        end

        def self.code
          :"googlefonts/name/familyname_first_char"
        end
      end
    end
  end
end
