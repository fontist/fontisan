# frozen_string_literal: true

# Autoload hub for the requirement classes (one per `type:` in the profile
# YAML).
module Fontisan
  module Validation
    module Requirements
      autoload :CheckRequirement, "fontisan/validation/requirements/check_requirement"
      autoload :CmapBmpCoverageRequirement, "fontisan/validation/requirements/cmap_requirements"
      autoload :CmapFormat4Requirement, "fontisan/validation/requirements/cmap_requirements"
      autoload :CmapGlyphIndicesRequirement, "fontisan/validation/requirements/cmap_requirements"
      autoload :CmapUnicodeMappingRequirement, "fontisan/validation/requirements/cmap_requirements"
      autoload :FieldAllNonzeroRequirement, "fontisan/validation/requirements/nonzero_requirements"
      autoload :FieldAnyNonzeroRequirement, "fontisan/validation/requirements/nonzero_requirements"
      autoload :FieldNonemptyRequirement, "fontisan/validation/requirements/field_nonempty_requirement"
      autoload :FieldOneOfRequirement, "fontisan/validation/requirements/field_one_of_requirement"
      autoload :FieldRangeRequirement, "fontisan/validation/requirements/field_range_requirement"
      autoload :FieldRelationRequirement, "fontisan/validation/requirements/field_relation_requirement"
      autoload :GlyfAccessibleRequirement, "fontisan/validation/requirements/glyf_requirements"
      autoload :GlyfNoClippingRequirement, "fontisan/validation/requirements/glyf_requirements"
      autoload :GlyfValidContoursRequirement, "fontisan/validation/requirements/glyf_requirements"
      autoload :NameRecordRequirement, "fontisan/validation/requirements/name_record_requirement"
      autoload :NameValueRequirement, "fontisan/validation/requirements/name_value_requirement"
      autoload :TablesRequiredRequirement, "fontisan/validation/requirements/tables_required_requirement"
    end
  end
end
