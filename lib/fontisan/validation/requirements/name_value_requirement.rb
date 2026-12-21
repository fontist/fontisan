# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # `name_value`: the English name string for `name_id` exists, is
      # non-empty and (when given) matches the pattern.
      class NameValueRequirement < Requirement
        attribute :name_id, :integer
        attribute :pattern, :string

        yaml do
          map "id", to: :id
          map "type", to: :type
          map "description", to: :description
          map "severity", to: :severity
          map "name_id", to: :name_id
          map "pattern", to: :pattern
        end

        def evaluate(font)
          name = table(font, "name")
          return [] if name.nil?

          location = "name.#{name_id}"
          value = name.english_name(name_id)
          if value.nil? || value.empty?
            return [issue("name record #{name_id} is missing or empty",
                          location: location)]
          end

          return [] if pattern.nil? || Regexp.new(pattern).match?(value)

          [issue("name record #{name_id} \"#{value}\" does not match #{pattern}",
                 location: location)]
        end
      end
    end
  end
end
