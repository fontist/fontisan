# frozen_string_literal: true

# Autoload hub for the Fontisan::Variation::Conversion namespace.
#
# Outline variation conversion (fontist/fontisan#538) turns a variable
# TrueType font (glyf + gvar) into a variable OpenType/CFF2 font and back:
#
# - gvar tuple deltas (IUP expanded, composites flattened, phantom
#   points/advances) become CFF2 blend operands over a shared region list
# - CFF2 blend deltas become gvar tuple deltas (box-quadratic approximation)
# - compatible variation stores and metrics tables (fvar, avar, STAT,
#   HVAR, VVAR, MVAR) are carried across

module Fontisan
  module Variation
    module Conversion
      autoload :BlendedNumber, "fontisan/variation/conversion/blended_number"
      autoload :Cff2CharStringWriter,
               "fontisan/variation/conversion/cff2_char_string_writer"
      autoload :Cff2QuadraticBuilder,
               "fontisan/variation/conversion/cff2_quadratic_builder"
      autoload :Cff2TableWriter,
               "fontisan/variation/conversion/cff2_table_writer"
      autoload :Cff2ToTtf, "fontisan/variation/conversion/cff2_to_ttf"
      autoload :CubicVariablePath,
               "fontisan/variation/conversion/cubic_variable_path"
      autoload :GvarTableWriter,
               "fontisan/variation/conversion/gvar_table_writer"
      autoload :HvarTableWriter,
               "fontisan/variation/conversion/hvar_table_writer"
      autoload :LinearPath, "fontisan/variation/conversion/linear_path"
      autoload :Region, "fontisan/variation/conversion/region_set"
      autoload :RegionSet, "fontisan/variation/conversion/region_set"
      autoload :RegionBasisBlendState,
               "fontisan/variation/conversion/region_basis_blend_state"
      autoload :TrueTypeGeometry,
               "fontisan/variation/conversion/true_type_geometry"
      autoload :TrueTypeGlyphWriter,
               "fontisan/variation/conversion/true_type_glyph_writer"
      autoload :TtfToCff2, "fontisan/variation/conversion/ttf_to_cff2"
    end
  end
end
