# frozen_string_literal: true

require "lutaml/model"

module Fontisan
  module Validation
    # Base class for the requirement classes: one per `type:` in the profile
    # YAML (mirrors `RequirementKind` in
    # `crates/fontisan/src/validation/profile.rs`).
    #
    # A requirement evaluates itself against a loaded font's typed model
    # (`Tables::*`) and returns `Models::ValidationReport::Issue` records;
    # an empty array means the font passed the requirement.
    class Requirement < Lutaml::Model::Serializable
      attribute :id, :string
      attribute :type, :string
      attribute :description, :string
      attribute :severity, :string, default: -> { "error" }

      # @param _font [Fontisan::SfntFont] the loaded font
      # @return [Array<Models::ValidationReport::Issue>]
      def evaluate(_font)
        raise NotImplementedError,
              "#{self.class.name} must implement #evaluate(font)"
      end

      protected

      # The issue this requirement raises. `category` is the requirement id.
      def issue(message, location: nil)
        Models::ValidationReport::Issue.new(
          severity: severity,
          category: id,
          message: message,
          location: location,
        )
      end

      # `font.table(tag)`, nil when the table is absent.
      def table(font, tag)
        return nil unless font.has_table?(tag)

        font.table(tag)
      end

      # The integer value of `table.field`; nil when the table or the field is
      # absent for this table version.
      def int_field(font, table_name, field)
        value = Model.table_field(font, table_name, field)
        return nil if value.nil?

        unless value.is_a?(Integer)
          raise ArgumentError,
                "model field #{table_name}.#{field} is not an integer"
        end

        value
      end
    end
  end
end
