# frozen_string_literal: true

require "lutaml/model"

module Fontisan
  module Validation
    # A named, ordered bundle of requirements plus metadata, loaded from
    # `validation/profiles/<name>.yml`.
    #
    # Mirrors `crates/fontisan/src/validation/profile.rs`; the YAML files are
    # byte-identical to `crates/fontisan/src/validation/profiles/` in
    # fontisan-rs (see the mirror spec).
    #
    # @example Loading a profile
    #   profile = Fontisan::Validation::Profile.from_yaml(File.read(path))
    #   profile.name         # => "default"
    #   profile.requirements # => [TablesRequiredRequirement, ...]
    class Profile < Lutaml::Model::Serializable
      PROFILES_DIR = File.expand_path("profiles", __dir__).freeze

      # The YAML `type:` discriminator -> requirement class (lutaml-model
      # polymorphic mapping).
      REQUIREMENT_CLASS_MAP = {
        "tables_required" => "Fontisan::Validation::Requirements::TablesRequiredRequirement",
        "field_one_of" => "Fontisan::Validation::Requirements::FieldOneOfRequirement",
        "field_range" => "Fontisan::Validation::Requirements::FieldRangeRequirement",
        "field_relation" => "Fontisan::Validation::Requirements::FieldRelationRequirement",
        "field_any_nonzero" => "Fontisan::Validation::Requirements::FieldAnyNonzeroRequirement",
        "field_all_nonzero" => "Fontisan::Validation::Requirements::FieldAllNonzeroRequirement",
        "field_nonempty" => "Fontisan::Validation::Requirements::FieldNonemptyRequirement",
        "name_record" => "Fontisan::Validation::Requirements::NameRecordRequirement",
        "name_value" => "Fontisan::Validation::Requirements::NameValueRequirement",
        "cmap_unicode_mapping" => "Fontisan::Validation::Requirements::CmapUnicodeMappingRequirement",
        "cmap_bmp_coverage" => "Fontisan::Validation::Requirements::CmapBmpCoverageRequirement",
        "cmap_format4" => "Fontisan::Validation::Requirements::CmapFormat4Requirement",
        "cmap_glyph_indices" => "Fontisan::Validation::Requirements::CmapGlyphIndicesRequirement",
        "glyf_accessible" => "Fontisan::Validation::Requirements::GlyfAccessibleRequirement",
        "glyf_no_clipping" => "Fontisan::Validation::Requirements::GlyfNoClippingRequirement",
        "glyf_valid_contours" => "Fontisan::Validation::Requirements::GlyfValidContoursRequirement",
        "check" => "Fontisan::Validation::Requirements::CheckRequirement",
      }.freeze

      attribute :name, :string
      attribute :description, :string
      attribute :import, :string, collection: true, default: -> { [] }
      attribute :loading_mode, :string
      attribute :severity_threshold, :string
      attribute :requirements, Fontisan::Validation::Requirement,
                collection: true, polymorphic: true

      yaml do
        map "name", to: :name
        map "description", to: :description
        map "import", to: :import
        map "loading_mode", to: :loading_mode
        map "severity_threshold", to: :severity_threshold
        map "requirements", to: :requirements, polymorphic: {
          attribute: "type",
          class_map: REQUIREMENT_CLASS_MAP,
        }
      end
    end
  end
end
