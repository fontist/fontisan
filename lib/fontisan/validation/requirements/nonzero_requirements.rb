# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # Shared logic for the multi-field non-zero rules.
      class BaseNonzeroRequirement < Requirement
        attribute :table, :string
        attribute :fields, :string, collection: true, default: -> { [] }

        yaml do
          map "id", to: :id
          map "type", to: :type
          map "description", to: :description
          map "severity", to: :severity
          map "table", to: :table
          map "fields", to: :fields
        end

        protected

        # The field values, or nil when the table is absent or any field is
        # absent for this table version (the rule is skipped).
        def values(font)
          return nil unless font.has_table?(table)

          values = fields.map { |field| Model.table_field(font, table, field) }
          return nil if values.any?(&:nil?)

          values
        end

        def field_list
          fields.map { |field| "#{table}.#{field}" }.join(", ")
        end

        def nonzero?(value)
          case value
          when Integer then !value.zero?
          when Array then value.any? { |b| b != 0 }
          when String then value.bytes.any? { |b| b != 0 }
          else !value.nil?
          end
        end
      end

      # `field_any_nonzero`: at least one listed field (or byte of a byte
      # field) is non-zero.
      class FieldAnyNonzeroRequirement < BaseNonzeroRequirement
        def evaluate(font)
          vals = values(font)
          return [] if vals.nil? || vals.any? { |v| nonzero?(v) }

          [issue("At least one of #{field_list} must be non-zero", location: table)]
        end
      end

      # `field_all_nonzero`: every listed field (or byte of a byte field) is
      # non-zero.
      class FieldAllNonzeroRequirement < BaseNonzeroRequirement
        def evaluate(font)
          vals = values(font)
          return [] if vals.nil? || vals.all? { |v| nonzero?(v) }

          [issue("All of #{field_list} must be non-zero", location: table)]
        end
      end
    end
  end
end
