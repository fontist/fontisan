# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # gvar strategy: keep per-glyph variation data for retained glyphs and
      # project tuple variation vectors onto retained axes.
      class Gvar
        # @param context [SubsetContext]
        # @param tag [String] "gvar"
        # @param table [Object] parsed or raw gvar table (unused)
        # @return [String] subset gvar bytes
        def self.call(context:, tag:, table:)
          _ = table
          raw = context.font.table_data(tag)
          return raw unless raw

          order = Variation::Subsetting::GlyphOrder.from_mapping(context.mapping)
          selection = context.state&.axis_selection
          Variation::Subsetting::GvarTable.new(raw).subset(
            order, axis_selection: selection
          )
        end
      end
    end
  end
end
