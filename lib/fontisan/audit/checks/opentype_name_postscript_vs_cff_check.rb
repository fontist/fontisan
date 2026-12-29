# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The name table PS name (ID 6) must match the CFF table FontName.
      #
      # Port of Fontspector's `opentype/name/postscript_vs_cff` check.
      class OpentypeNamePostscriptVsCffCheck < Check
        def self.call(font)
          return [] unless font.has_table?("CFF ")

          cff = font.table("CFF ")
          return [] unless cff

          names = cff.font_names
          if names.length > 1
            return [issue(severity: :error,
                          message: "Unexpected number of font names in CFF table.",
                          location: "CFF.nameIndex")]
          end
          cff_name = names.first
          raise "Error reading CFF table: no font name found" if cff_name.nil?

          name = font.has_table?("name") ? font.table("name") : nil
          name&.decode_all_strings
          string = name&.name_records&.find { |r| r.name_id == 6 }&.string
          if string && cff_name.to_s != string
            return [issue(severity: :error,
                          message: "Name table PostScript name '#{string}' " \
                                   "does not match CFF table FontName " \
                                   "'#{cff_name}'.",
                          location: "name.nameID.6")]
          end
          []
        end

        def self.code
          :"opentype/name/postscript_vs_cff"
        end
      end
    end
  end
end
