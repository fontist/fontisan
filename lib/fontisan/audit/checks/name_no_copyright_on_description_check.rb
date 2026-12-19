# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The name table's Description records (name ID 10) must not contain
      # copyright notices.
      #
      # Port of Fontspector's `name/no_copyright_on_description` check.
      class NameNoCopyrightOnDescriptionCheck < Check
        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          descriptions = name.name_records.select do |rec|
            rec.name_id == Tables::Name::DESCRIPTION
          end
          offending = descriptions.any? do |rec|
            rec.string.to_s.include?("opyright")
          end
          return [] unless offending

          [issue(severity: :error,
                 message: "Some name records with ID=10 (NameID.DESCRIPTION) " \
                          "containing copyright info should be removed (perhaps " \
                          "these were added by a longstanding FontLab Studio 5.x " \
                          "bug that copied copyright notices to them.)",
                 location: "name.nameID.10")]
        end

        def self.code
          :"name/no_copyright_on_description"
        end
      end
    end
  end
end
