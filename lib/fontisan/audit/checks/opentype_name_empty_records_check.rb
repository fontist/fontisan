# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The name table must not contain empty records in supported encodings.
      #
      # Port of Fontspector's `opentype/name/empty_records` check.
      class OpentypeNameEmptyRecordsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          name.name_records.filter_map do |rec|
            next unless supported_encoding?(rec.platform_id, rec.encoding_id)

            value = rec.string
            next unless value.nil? || value.strip.empty?

            issue(
              severity: :error,
              message: "Empty name record found for name ID=#{rec.name_id} " \
                       "platform ID=#{rec.platform_id} encoding " \
                       "ID=#{rec.encoding_id} language ID=#{rec.language_id}",
              location: "name.#{rec.platform_id}/#{rec.encoding_id}/" \
                        "#{rec.language_id}/#{rec.name_id}",
            )
          end
        end

        def self.supported_encoding?(platform_id, encoding_id)
          return true if platform_id.zero?

          [[1, 0], [3, 0], [3, 1], [3, 10]].include?([platform_id, encoding_id])
        end
        private_class_method :supported_encoding?

        def self.code
          :"opentype/name/empty_records"
        end
      end
    end
  end
end
