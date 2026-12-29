# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name ID 4 (Full font name) must start with the family name (name IDs 1,
      # 16 or 21).
      #
      # Port of Fontspector's `opentype/name/match_familyname_fullfont` check.
      class OpentypeNameMatchFamilynameFullfontCheck < Check
        FULL_NAME_ID = 4
        FAMILY_NAME_IDS = [1, 16, 21].freeze

        def self.call(font)
          name = font.has_table?("name") ? font.table("name") : nil
          name&.decode_all_strings
          full_names = strings(name, FULL_NAME_ID)
          if full_names.empty?
            return [issue(severity: :error,
                          message: "Font is missing a Full Name entry",
                          location: "name.nameID.4")]
          end
          family_names = FAMILY_NAME_IDS.flat_map { |id| strings(name, id) }
          full_names.each do |value|
            next if family_names.any? { |family| value.start_with?(family) }

            return [issue(severity: :error,
                          message: "Full font name '#{value}' does not start " \
                                   "with the family name '#{family_names.join(', ')}'",
                          location: "name.nameID.4")]
          end
          []
        end

        def self.strings(name, name_id)
          return [] unless name

          name.name_records.filter_map do |rec|
            rec.string if rec.name_id == name_id
          end
        end
        private_class_method :strings

        def self.code
          :"opentype/name/match_familyname_fullfont"
        end
      end
    end
  end
end
