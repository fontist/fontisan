# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name table strings should not contain line breaks.
      #
      # Port of Fontspector's `googlefonts/name/line_breaks` check.
      class GooglefontsNameLineBreaksCheck < Check
        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          name.name_records.filter_map do |rec|
            value = rec.string
            next if value.nil? || !value.include?("\n")

            issue(
              severity: :error,
              message: "Name entry #{rec.name_id} on platform " \
                       "#{rec.platform_id} contains a line-break.",
              location: "name.#{rec.platform_id}/#{rec.encoding_id}/" \
                        "#{rec.language_id}/#{rec.name_id}",
            )
          end
        end

        def self.code
          :"googlefonts/name/line_breaks"
        end
      end
    end
  end
end
