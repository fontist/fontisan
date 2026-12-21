# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # `field_nonempty`: the text/byte field `table.field` is non-empty.
      class FieldNonemptyRequirement < Requirement
        attribute :table, :string
        attribute :field, :string

        yaml do
          map "id", to: :id
          map "type", to: :type
          map "description", to: :description
          map "severity", to: :severity
          map "table", to: :table
          map "field", to: :field
        end

        def evaluate(font)
          return [] unless font.has_table?(table)

          value = Model.table_field(font, table, field)
          return [] if value.nil?

          nonempty = case value
                     when String, Array then !value.empty?
                     else true
                     end
          return [] if nonempty

          location = "#{table}.#{field}"
          [issue("#{location} is empty", location: location)]
        end
      end
    end
  end
end
