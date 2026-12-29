# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The name table license URL (ID 14) must match the license description
      # (ID 13).
      #
      # Port of Fontspector's `googlefonts/name/license_url` check.
      class GooglefontsNameLicenseUrlCheck < Check
        License = Struct.new(:filename, :url, :placeholder)

        LEGACY_UFL_FAMILIES = ["Ubuntu", "Ubuntu Sans", "Ubuntu Mono",
                               "Ubuntu Sans Mono"].freeze
        KNOWN_LICENSES = [
          License.new(
            "OFL.txt",
            "https://openfontlicense.org",
            "This Font Software is licensed under the SIL Open Font License, " \
            "Version 1.1. This license is available with a FAQ at: " \
            "https://openfontlicense.org",
          ),
          License.new(
            "LICENSE.txt",
            "https://www.apache.org/licenses/LICENSE-2.0",
            "Licensed under the Apache License, Version 2.0",
          ),
          License.new(
            "UFL.txt",
            "https://www.ubuntu.com/legal/terms-and-policies/font-licence",
            "Licensed under the Ubuntu Font Licence 1.0.",
          ),
        ].freeze

        def self.call(font)
          name = font.has_table?("name") ? font.table("name") : nil
          return [] unless name

          name.decode_all_strings
          records = name.name_records
          problems = []
          detected = nil
          strings(records, 13).each do |desc|
            if desc.include?("http://")
              problems << issue(
                severity: :warning,
                message: "Please consider using HTTPS URLs in the license description",
                location: "name.nameID.13",
              )
            end
            detected = identify_license(desc)
            break if detected
          end

          if detected.equal?(KNOWN_LICENSES[2]) &&
              !LEGACY_UFL_FAMILIES.include?(FontFacts.best_familyname(font))
            problems << issue(
              severity: :error,
              message: "The Ubuntu Font License is only acceptable on the Google " \
                       "Fonts collection for legacy font families that already " \
                       "adopted such license. New Families should use either " \
                       "Apache or Open Font License.",
              location: "name.nameID.14",
            )
            return problems
          end

          if detected
            expected_url = detected.url
            strings(records, 14).each do |found_url|
              if found_url.include?("http://")
                problems << issue(
                  severity: :warning,
                  message: "Please consider using HTTPS URLs in the license info URL",
                  location: "name.nameID.14",
                )
              end
              if found_url.gsub("http://", "https://") == expected_url
                return problems
              elsif found_url.include?("scripts.sil.org/OFL")
                problems << issue(
                  severity: :warning,
                  message: "OFL url is no longer \"https://scripts.sil.org/OFL\". " \
                           "Use 'https://openfontlicense.org' instead.",
                  location: "name.nameID.14",
                )
              else
                problems << issue(
                  severity: :error,
                  message: "Licensing inconsistency in name table entries! " \
                           "NameID=LICENSE_DESCRIPTION (LICENSE DESCRIPTION) " \
                           "indicates #{detected.filename.sub('.txt', '')} " \
                           "licensing, but NameID=LICENSE_URL (LICENSE URL) has " \
                           "'#{found_url}'. Expected: '#{expected_url}'",
                  location: "name.nameID.14",
                )
              end
            end
          end

          # Fontspector emits a skip status when no license can be inferred;
          # the audit models no skip severity, so only the warnings remain.
          problems
        end

        def self.strings(records, name_id)
          records.filter_map { |rec| rec.string if rec.name_id == name_id }
        end
        private_class_method :strings

        def self.identify_license(desc)
          normalized = desc.gsub("http://", "https://")
          KNOWN_LICENSES.find { |license| normalized == license.placeholder }
        end
        private_class_method :identify_license

        def self.code
          :"googlefonts/name/license_url"
        end
      end
    end
  end
end
