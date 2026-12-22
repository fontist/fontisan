# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # `name_record`: the `name` table has a record for the platform,
      # encoding and language.
      class NameRecordRequirement < Requirement
        attribute :platform_id, :integer
        attribute :encoding_id, :integer
        attribute :language_id, :integer

        yaml do
          map "id", to: :id
          map "type", to: :type
          map "description", to: :description
          map "severity", to: :severity
          map "platform_id", to: :platform_id
          map "encoding_id", to: :encoding_id
          map "language_id", to: :language_id
        end

        def evaluate(font)
          name = table(font, "name")
          return [] if name.nil?

          found = name.name_records.any? do |rec|
            rec.platform_id == platform_id &&
              rec.encoding_id == encoding_id &&
              rec.language_id == language_id
          end
          return [] if found

          [issue("name table has no record with platform #{platform_id}, " \
                 "encoding #{encoding_id}, language #{language_id}",
                 location: "name")]
        end
      end
    end
  end
end
