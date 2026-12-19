# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name table records must not have leading or trailing spaces.
      #
      # Port of Fontspector's `name/trailing_spaces` check.
      class NameTrailingSpacesCheck < Check
        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          name.name_records.each_with_object([]) do |rec, issues|
            value = rec.string
            next if value.nil? || value.empty?

            info = "#{rec.platform_id}/#{rec.encoding_id}/" \
                   "#{rec.language_id}/#{rec.name_id}"
            if value != value.rstrip
              issues << issue(severity: :error,
                              message: "Name table record #{info} has trailing " \
                                       "spaces that must be removed: `#{value}`",
                              location: "name.#{info}")
            end
            if value != value.lstrip
              issues << issue(severity: :error,
                              message: "Name table record #{info} has leading " \
                                       "spaces that must be removed: `#{value}`",
                              location: "name.#{info}")
            end
          end
        end

        def self.code
          :"name/trailing_spaces"
        end
      end
    end
  end
end
