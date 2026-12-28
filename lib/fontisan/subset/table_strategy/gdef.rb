# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # GDEF strategy: layout-aware subsetting when enabled, else pass-through.
      class Gdef
        def self.call(context:, tag:, table:)
          data = context.font.table_data[tag]
          return data unless Layout.enabled?(context.options)

          Layout.subset_gdef(data, context.mapping) || data
        end
      end
    end
  end
end
