# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # `field_relation`: `left <op> right` between two integer model fields
      # (`table.field` paths).
      class FieldRelationRequirement < Requirement
        OPERATORS = {
          "<" => :<,
          "<=" => :<=,
          ">" => :>,
          ">=" => :>=,
          "==" => :==,
          "!=" => :!=,
        }.freeze

        attribute :left, :string
        attribute :op, :string
        attribute :right, :string

        yaml do
          map "id", to: :id
          map "type", to: :type
          map "description", to: :description
          map "severity", to: :severity
          map "left", to: :left
          map "op", to: :op
          map "right", to: :right
        end

        def evaluate(font)
          left_value = path_field(font, left)
          return [] if left_value.nil?

          right_value = path_field(font, right)
          return [] if right_value.nil?

          return [] if left_value.public_send(OPERATORS.fetch(op), right_value)

          [issue("#{left} (#{left_value}) must be #{op} #{right} (#{right_value})",
                 location: left)]
        end

        private

        def path_field(font, path)
          table_name, field = path.split(".", 2)
          int_field(font, table_name, field)
        end
      end
    end
  end
end
