# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # Fvar strategy: glyph subsetting leaves fvar unchanged; when an axis
      # selection is active the axis records and instance coordinates are
      # rewritten for the retained axes.
      class Fvar
        # @param context [SubsetContext]
        # @param tag [String] "fvar"
        # @param table [Object] parsed or raw fvar table (unused)
        # @return [String] subset fvar bytes
        def self.call(context:, tag:, table:)
          _ = table
          raw = context.font.table_data(tag)
          return raw unless raw

          selection = context.state&.axis_selection
          return raw if selection.nil? || selection.identity?

          Variation::Subsetting::FvarTable.new(raw).subset_axes(selection.keep_indices)
        end
      end
    end
  end
end
