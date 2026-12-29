# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2.fsSelection bit 8 (WWS) must be set iff the font has no WWS
      # family/subfamily names (name IDs 21/22).
      #
      # Port of Fontspector's `opentype/fsselection_wws` check.
      class OpentypeFsselectionWwsCheck < Check
        WWS_BIT = 0x0100
        WWS_FAMILY_NAME_ID = 21
        WWS_SUBFAMILY_NAME_ID = 22

        def self.call(font)
          return [] unless font.has_table?("OS/2")

          os2 = font.table("OS/2")
          return [] unless os2

          wws_set = (os2.fs_selection.to_i & WWS_BIT) != 0
          has_family = has_name_id?(font, WWS_FAMILY_NAME_ID)
          has_subfamily = has_name_id?(font, WWS_SUBFAMILY_NAME_ID)
          has_names = has_family || has_subfamily
          issues = []
          if wws_set && has_names
            issues << issue(
              severity: :warning,
              message: "OS/2 fsSelection WWS bit is set, but the font has name " \
                       "IDs 21/22 (WWS Family/Subfamily). The WWS bit should " \
                       "only be set when the font's naming is already " \
                       "WWS-conformant without needing IDs 21/22.",
              location: "OS/2.fsSelection",
            )
          end
          if !wws_set && !has_names
            issues << issue(
              severity: :warning,
              message: "OS/2 fsSelection WWS bit is not set, and the font does " \
                       "not have name IDs 21/22 (WWS Family/Subfamily). If the " \
                       "font's naming is WWS-conformant, the WWS bit should be " \
                       "set.",
              location: "OS/2.fsSelection",
            )
          end
          issues
        end

        def self.has_name_id?(font, name_id)
          return false unless font.has_table?("name")

          name = font.table("name")
          return false unless name

          name.decode_all_strings
          name.name_records.any? { |rec| rec.name_id == name_id && rec.string }
        end
        private_class_method :has_name_id?

        def self.code
          :"opentype/fsselection_wws"
        end
      end
    end
  end
end
