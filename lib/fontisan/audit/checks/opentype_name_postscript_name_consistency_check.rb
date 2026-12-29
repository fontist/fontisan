# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name ID 6 (PostScript name) must be the same across all name records.
      #
      # Port of Fontspector's `opentype/name/postscript_name_consistency` check.
      class OpentypeNamePostscriptNameConsistencyCheck < Check
        POSTSCRIPT_NAME_ID = 6

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          values = name.name_records.filter_map do |rec|
            rec.string if rec.name_id == POSTSCRIPT_NAME_ID
          end.uniq
          return [] if values.size <= 1

          [issue(severity: :error,
                 message: "More than one entry found for PostScript name; we " \
                          "got: #{values.join(', ')}",
                 location: "name.nameID.6")]
        end

        def self.code
          :"opentype/name/postscript_name_consistency"
        end
      end
    end
  end
end
