# frozen_string_literal: true

# Autoload hub for the Fontisan::Variation::Instancing namespace.

module Fontisan
  module Variation
    # Static instancing of variable fonts: gvar/HVAR/CFF2 outline delta
    # application, MVAR/cvar/GPOS/GDEF resolution, and glyph/metric rebuilding.
    module Instancing
      autoload :AxisSpace, "fontisan/variation/instancing/axis_space"
      autoload :BinaryHelpers, "fontisan/variation/instancing/binary_helpers"
      autoload :Cff2CharstringWriter,
               "fontisan/variation/instancing/cff2_charstring_writer"
      autoload :Cff2Instancer, "fontisan/variation/instancing/cff2_instancer"
      autoload :ColrInstancer, "fontisan/variation/instancing/colr_instancer"
      autoload :CvarReader, "fontisan/variation/instancing/cvar_reader"
      autoload :FeatureVariationResolver,
               "fontisan/variation/instancing/feature_variation_resolver"
      autoload :GdefRewriter, "fontisan/variation/instancing/gdef_rewriter"
      autoload :GlyphOutline, "fontisan/variation/instancing/glyph_outline"
      autoload :GposVariationResolver,
               "fontisan/variation/instancing/gpos_variation_resolver"
      autoload :GvarReader, "fontisan/variation/instancing/gvar_reader"
      autoload :InstanceNaming,
               "fontisan/variation/instancing/instance_naming"
      autoload :ItemVariationStore,
               "fontisan/variation/instancing/item_variation_store"
      autoload :LayoutInstancer, "fontisan/variation/instancing/layout_instancer"
      autoload :MvarApplier, "fontisan/variation/instancing/mvar_applier"
      autoload :NameRewriter, "fontisan/variation/instancing/name_rewriter"
      autoload :TrueTypeInstancer,
               "fontisan/variation/instancing/true_type_instancer"
      autoload :TupleScalar, "fontisan/variation/instancing/tuple_scalar"

      module_function

      # Pick the static instancer for the outline format of +tables+.
      #
      # @param tables [Hash{String=>String}] raw variable font tables
      # @param coordinates [Hash{String=>Numeric}] axis tag => user value
      # @return [Cff2Instancer, TrueTypeInstancer]
      def for(tables, coordinates)
        if tables["CFF2"]
          Cff2Instancer.new(tables, coordinates)
        else
          TrueTypeInstancer.new(tables, coordinates)
        end
      end
    end
  end
end
