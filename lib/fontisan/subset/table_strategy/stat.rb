# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # STAT strategy: remove design axes whose fvar axis was pruned and
      # drop/remap AxisValue records accordingly.
      class Stat
        # @param context [SubsetContext]
        # @param tag [String] "STAT"
        # @param table [Object] parsed or raw STAT table (unused)
        # @return [String] subset STAT bytes
        def self.call(context:, tag:, table:)
          _ = table
          raw = context.font.table_data(tag)
          return raw unless raw

          selection = context.state&.axis_selection
          return raw if selection.nil? || selection.identity?

          Variation::Subsetting::StatTable.new(raw).prune_axes(selection.dropped_axis_tags)
        end
      end
    end
  end
end
