# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # `field_one_of`: the integer field `table.field` must be in `values`.
      class FieldOneOfRequirement < Requirement
        attribute :table, :string
        attribute :field, :string
        attribute :values, :integer, collection: true, default: -> { [] }

        yaml do
          map "id", to: :id
          map "type", to: :type
          map "description", to: :description
          map "severity", to: :severity
          map "table", to: :table
          map "field", to: :field
          map "values", to: :values
        end

        def evaluate(font)
          value = int_field(font, table, field)
          return [] if value.nil? || values.include?(value)

          location = "#{table}.#{field}"
          [issue("#{location} is #{value} but must be one of: #{values.join(', ')}",
                 location: location)]
        end
      end
    end
  end
end
