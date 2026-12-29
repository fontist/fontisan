# frozen_string_literal: true

# Autoload hub for the Fontisan::Variation::Subsetting namespace.
#
# These helpers rewrite the binary variation tables (fvar, avar, STAT,
# gvar, cvar, HVAR, VVAR, MVAR and the CFF2 ItemVariationStore) for
# glyph subsetting and design-axis pruning. They operate on raw table
# bytes so they can be shared by both the [Variation::Subsetter] API
# and the [Subset::TableStrategy] pipeline.

module Fontisan
  module Variation
    module Subsetting
      autoload :AxisSelection, "fontisan/variation/subsetting/axis_selection"
      autoload :AvarTable, "fontisan/variation/subsetting/avar_table"
      autoload :Cff2BlendRewriter,
               "fontisan/variation/subsetting/cff2_blend_rewriter"
      autoload :Cff2Table, "fontisan/variation/subsetting/cff2_table"
      autoload :CvarTable, "fontisan/variation/subsetting/cvar_table"
      autoload :DeltaSetIndexMap, "fontisan/variation/subsetting/delta_set_index_map"
      autoload :FvarTable, "fontisan/variation/subsetting/fvar_table"
      autoload :GlyphOrder, "fontisan/variation/subsetting/glyph_order"
      autoload :GvarTable, "fontisan/variation/subsetting/gvar_table"
      autoload :ItemVariationStore, "fontisan/variation/subsetting/item_variation_store"
      autoload :MetricsTable, "fontisan/variation/subsetting/metrics_table"
      autoload :MvarTable, "fontisan/variation/subsetting/mvar_table"
      autoload :StatTable, "fontisan/variation/subsetting/stat_table"
      autoload :TupleVariationHeader, "fontisan/variation/subsetting/tuple_variation_header"
    end
  end
end
