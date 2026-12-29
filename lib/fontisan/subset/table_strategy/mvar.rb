# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # MVAR strategy: glyph subsetting leaves MVAR unchanged; axis pruning
      # filters its variation store regions.
      class Mvar
        # @param context [SubsetContext]
        # @param tag [String] "MVAR"
        # @param table [Object] parsed or raw MVAR table (unused)
        # @return [String] subset MVAR bytes
        def self.call(context:, tag:, table:)
          _ = table
          raw = context.font.table_data(tag)
          return raw unless raw

          selection = context.state&.axis_selection
          Variation::Subsetting::MvarTable.new(raw).subset(selection)
        end
      end
    end
  end
end
