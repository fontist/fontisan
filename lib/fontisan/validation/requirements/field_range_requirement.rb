# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # `field_range`: the integer field `table.field` (or its absolute value
      # when `abs: true`) must lie in the inclusive range `min..max`.
      class FieldRangeRequirement < Requirement
        attribute :table, :string
        attribute :field, :string
        attribute :min, :integer
        attribute :max, :integer
        attribute :abs, :boolean, default: -> { false }

        yaml do
          map "id", to: :id
          map "type", to: :type
          map "description", to: :description
          map "severity", to: :severity
          map "table", to: :table
          map "field", to: :field
          map "min", to: :min
          map "max", to: :max
          map "abs", to: :abs
        end

        def evaluate(font)
          raw = int_field(font, table, field)
          return [] if raw.nil?

          value = abs ? raw.abs : raw
          return [] if (min.nil? || value >= min) && (max.nil? || value <= max)

          location = "#{table}.#{field}"
          [issue("#{location} is #{value} but #{bound}", location: location)]
        end

        private

        def bound
          if min && max
            "must be between #{min} and #{max}"
          elsif min
            "must be >= #{min}"
          else
            "must be <= #{max}"
          end
        end
      end
    end
  end
end
