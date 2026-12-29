# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # Avar strategy: filter per-axis segment maps to the retained axes.
      class Avar
        # @param context [SubsetContext]
        # @param tag [String] "avar"
        # @param table [Object] parsed or raw avar table (unused)
        # @return [String] subset avar bytes
        def self.call(context:, tag:, table:)
          _ = table
          raw = context.font.table_data(tag)
          return raw unless raw

          selection = context.state&.axis_selection
          return raw if selection.nil? || selection.identity?

          Variation::Subsetting::AvarTable.new(raw).subset_axes(selection.keep_indices)
        end
      end
    end
  end
end
