# frozen_string_literal: true

module Fontisan
  # Audit-layer validation axes. Each check is a standalone module that
  # produces structured issues when run against a loaded font. Checks
  # are MECE by design: one concern per check (checksums, glyph names,
  # cmap subtables, OTS compatibility, collection integrity, etc.).
  #
  # Checks are the spot-check requirement kind of the unified validation
  # system (`Fontisan::Validation`, docs/validation-unification.md): profiles
  # reference them by code (`type: check`). They produce detailed
  # `Models::ValidationReport::Issue` records so the consumer knows exactly
  # what failed and where.
  #
  # @see Models::ValidationReport::Issue
  module Audit
    autoload :Check, "fontisan/audit/check"
    autoload :CheckRegistry, "fontisan/audit/check_registry"
    autoload :Checks, "fontisan/audit/checks"
    autoload :GdefClasses, "fontisan/audit/gdef_classes"
    autoload :GlyphNames, "fontisan/audit/glyph_names"
    autoload :DesiredGlyphData, "fontisan/audit/desired_glyph_data"
    autoload :FontFacts, "fontisan/audit/font_facts"
    autoload :GooglefontsData, "fontisan/audit/googlefonts_data"
    autoload :StatTable, "fontisan/audit/stat_table"
    autoload :UnicodeCategories, "fontisan/audit/unicode_categories"
    autoload :OutlineGeometry, "fontisan/audit/outline_geometry"
    autoload :Unicode17, "fontisan/audit/unicode17"
    autoload :LayoutData, "fontisan/audit/layout_data"
    autoload :AxisRegistry, "fontisan/audit/axis_registry"
    autoload :ExpectedFont, "fontisan/audit/expected_font"
    autoload :FontStyle, "fontisan/audit/font_style"
    autoload :FontspectorUtil, "fontisan/audit/fontspector_util"
    autoload :Wave21Support, "fontisan/audit/wave21_support"
    autoload :GsubShaper, "fontisan/audit/gsub_shaper"
    autoload :ExpectedFontNames, "fontisan/audit/expected_font_names"
  end
end
