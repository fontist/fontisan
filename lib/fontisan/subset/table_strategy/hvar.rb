# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # HVAR strategy: filter advance-width/LSB/RSB maps and variation store
      # items for compacted glyph IDs and prune variation regions on axis
      # subsetting.
      class Hvar
        # @param context [SubsetContext]
        # @param tag [String] "HVAR"
        # @param table [Object] parsed or raw HVAR table (unused)
        # @return [String] subset HVAR bytes
        def self.call(context:, tag:, table:)
          _ = table
          raw = context.font.table_data(tag)
          return raw unless raw

          order = Variation::Subsetting::GlyphOrder.from_mapping(context.mapping)
          Variation::Subsetting::MetricsTable.new(tag, raw).subset(
            order, axis_selection: context.state&.axis_selection
          )
        end
      end
    end
  end
end
