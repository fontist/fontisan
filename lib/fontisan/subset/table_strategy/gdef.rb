# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # GDEF strategy: layout-aware subsetting. As with GSUB/GPOS, GDEF's
      # glyph-indexed structures must be rewritten or the subset fails
      # closed rather than passing stale glyph IDs through.
      class Gdef
        TAG = "GDEF"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          unless Layout.enabled?(context.options)
            raise Fontisan::SubsettingError,
                  "GDEF: layout-aware subsetting is disabled; cannot rewrite GDEF " \
                  "with layout_subset: false (use profile 'web' with layout_subset: true)"
          end

          result = Layout.subset_gdef(data, context.mapping)
          if result.nil?
            raise Fontisan::SubsettingError,
                  "GDEF: layout-aware subsetting failed on malformed or unsupported data"
          end

          result
        end
      end
    end
  end
end
