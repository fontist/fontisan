# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # Name strategy: name records don't reference glyph IDs. The web
      # layout-aware subsetter prunes name records to IDs 0-6 plus IDs
      # referenced by retained variation tables (fvar axis/instance names
      # and STAT axis/value names).
      class Name
        # @param context [SubsetContext]
        # @param tag [String] "name"
        # @param table [Name] parsed name table (unused)
        # @return [String] source or pruned name bytes
        def self.call(context:, tag:, table:)
          data = context.font.table_data[tag]
          return Layout.subset_name(data, variation_name_ids(context.font)) if Layout.enabled?(context.options)

          data
        end

        # Name IDs referenced by fvar and STAT.
        #
        # @param font [SfntFont]
        # @return [Array<Integer>]
        def self.variation_name_ids(font)
          ids = []
          fvar_raw = font.table_data("fvar")
          if fvar_raw
            fvar = Variation::Subsetting::FvarTable.new(fvar_raw)
            ids.concat(fvar.axis_name_ids)
            ids.concat(fvar.instance_name_ids)
          end
          stat_raw = font.table_data("STAT")
          if stat_raw
            ids.concat(Variation::Subsetting::StatTable.new(stat_raw).name_ids)
          end
          ids.uniq
        end
        private_class_method :variation_name_ids
      end
    end
  end
end
