# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # cvar strategy: cvar has no glyph-indexed data; axis pruning filters
      # the tuple variation headers.
      class Cvar
        # @param context [SubsetContext]
        # @param tag [String] "cvar"
        # @param table [Object] parsed or raw cvar table (unused)
        # @return [String] subset cvar bytes
        def self.call(context:, tag:, table:)
          _ = table
          raw = context.font.table_data(tag)
          return raw unless raw

          selection = context.state&.axis_selection
          return raw if selection.nil? || selection.identity?

          Variation::Subsetting::CvarTable.new(raw).subset(selection)
        end
      end
    end
  end
end
