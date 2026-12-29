# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name ID 5 version strings must follow "Version X.Y" with X.Y >= 1.000.
      #
      # Port of Fontspector's `googlefonts/name/version_format` check.
      class GooglefontsNameVersionFormatCheck < Check
        VALID_VERSION_RE = /Version\s0*[1-9][0-9]*\.\d+/.freeze

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          name.name_records.filter_map do |rec|
            next unless rec.name_id == 5

            value = rec.string
            next if value.nil?
            next if VALID_VERSION_RE.match?(value)

            issue(
              severity: :error,
              message: "The NameID.VERSION_STRING (nameID=5) value must follow " \
                       "the pattern \"Version X.Y\" with X.Y greater than or " \
                       "equal to 1.000.\n\nThe \"Version\" prefix is a " \
                       "recommendation given by the OpenType spec.\n\nCurrent " \
                       "version string is: \"#{value}\"",
              location: "name.nameID.5",
            )
          end
        end

        def self.code
          :"googlefonts/name/version_format"
        end
      end
    end
  end
end
