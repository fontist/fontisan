# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # GPOS strategy: layout-aware subsetting. A layout table cannot be
      # passed through with stale glyph IDs (or lookup indices) after glyph
      # IDs are renumbered, so when layout subsetting is disabled or the
      # rewrite fails the strategy fails closed with SubsettingError.
      class Gpos
        TAG = "GPOS"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          unless Layout.enabled?(context.options)
            raise Fontisan::SubsettingError,
                  "GPOS: layout-aware subsetting is disabled; cannot rewrite GPOS " \
                  "with layout_subset: false (use profile 'web' with layout_subset: true)"
          end

          result = Layout.subset_gpos(data, context.mapping)
          if result.nil?
            raise Fontisan::SubsettingError,
                  "GPOS: layout-aware subsetting failed on malformed or unsupported data"
          end

          result
        end
      end
    end
  end
end
