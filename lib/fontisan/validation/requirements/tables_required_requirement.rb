# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # `tables_required`: every listed table must be present — the rule that
      # reports table absence (one issue per missing table).
      class TablesRequiredRequirement < Requirement
        attribute :tables, :string, collection: true, default: -> { [] }

        yaml do
          map "id", to: :id
          map "type", to: :type
          map "description", to: :description
          map "severity", to: :severity
          map "tables", to: :tables
        end

        def evaluate(font)
          tables.reject { |tag| font.has_table?(tag) }.map do |tag|
            issue("Required table '#{tag}' is missing", location: tag)
          end
        end
      end
    end
  end
end
