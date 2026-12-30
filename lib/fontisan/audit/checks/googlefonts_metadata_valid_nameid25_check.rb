# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Italic variable fonts must have a name ID 25 ending in "Italic" and
      # containing no spaces.
      #
      # Port of Fontspector's `googlefonts/metadata/valid_nameid25` check.
      class GooglefontsMetadataValidNameid25Check < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          style = FontStyle.style(font)
          return [] unless style&.include?("Italic")

          issues = []
          FontStyle.name_strings(font, 25).each do |name|
            unless name.end_with?("Italic")
              issues << issue(
                severity: :error,
                message: "Name ID 25 must end with \"Italic\" for Italic fonts.",
                location: "name.nameID.25",
              )
            end
            if name.include?(" ")
              issues << issue(
                severity: :error,
                message: "Name ID 25 must not contain spaces.",
                location: "name.nameID.25",
              )
            end
          end
          issues
        end

        def self.code
          :"googlefonts/metadata/valid_nameid25"
        end
      end
    end
  end
end
