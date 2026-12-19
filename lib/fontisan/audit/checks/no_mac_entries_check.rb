# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name records must not use the legacy Macintosh platform (1): Apple
      # stopped producing them and they are not needed.
      #
      # Port of Fontspector's `no_mac_entries` check.
      class NoMacEntriesCheck < Check
        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.name_records.filter_map do |rec|
            next unless rec.platform_id == Tables::Name::PLATFORM_MACINTOSH

            issue(severity: :error,
                  message: "Please remove name ID #{rec.name_id} " \
                           "(Macintosh platform=1 name record)",
                  location: "name.nameID.#{rec.name_id}.platform")
          end
        end

        def self.code
          :no_mac_entries
        end
      end
    end
  end
end
