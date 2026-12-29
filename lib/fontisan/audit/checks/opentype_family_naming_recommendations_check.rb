# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name ID string lengths must be within the OpenType recommendations.
      #
      # Port of Fontspector's `opentype/family_naming_recommendations` check.
      class OpentypeFamilyNamingRecommendationsCheck < Check
        NAME_LIMITS = [
          [4, 63, "FULL_NAME"],
          [6, 63, "POSTSCRIPT_NAME"],
          [1, 31, "FAMILY_NAME"],
          [2, 31, "SUBFAMILY_NAME"],
          [16, 31, "TYPOGRAPHIC_FAMILY_NAME"],
          [17, 31, "TYPOGRAPHIC_SUBFAMILY_NAME"],
        ].freeze

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          issues = []
          NAME_LIMITS.each do |name_id, max, label|
            strings_for(name, name_id).each do |value|
              next unless value.bytesize > max

              issues << issue(
                severity: :info,
                message: "#{label} (\"#{value}\") is too long " \
                         "(#{value.bytesize} > #{max})",
                location: "name.nameID.#{name_id}",
              )
            end
          end
          issues
        end

        def self.strings_for(name, name_id)
          name.name_records.filter_map do |rec|
            rec.string if rec.name_id == name_id
          end
        end
        private_class_method :strings_for

        def self.code
          :"opentype/family_naming_recommendations"
        end
      end
    end
  end
end
