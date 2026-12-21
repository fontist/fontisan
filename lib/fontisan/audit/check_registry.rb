# frozen_string_literal: true

module Fontisan
  module Audit
    # Central registry of audit checks. A profile is a named subset of
    # checks (e.g. +:ots+, +:structural+). The +:default+ profile runs
    # every registered check.
    #
    # Profiles let callers opt into specific validation axes without
    # running everything — e.g. +fontisan audit font.ttf --validate ots+
    # runs only the OTS compatibility check.
    #
    # @example Run all checks
    #   CheckRegistry.for(:default)  # => [TableDirectoryCheck, ...]
    #
    # @example Run a specific profile
    #   CheckRegistry.for(:ots)      # => [OtsCompatibilityCheck]
    class CheckRegistry
      # Per-table OT conformance checks (axis 14 — full OT spec coverage).
      OT_TABLE_CHECKS = %i[ot_head ot_hhea ot_maxp ot_os2 ot_name ot_post
                           ot_kern ot_cff ot_glyf ot_layout].freeze

      PROFILES = {
        default: %i[table_directory glyph_names cmap ots_compatibility
                    collection_integrity variable_font hinting woff2_validation
                    format_round_trip opentype_conformance naming_consistency
                    ot_head ot_hhea ot_maxp ot_os2 ot_name ot_post ot_kern
                    ot_cff ot_glyf ot_layout],
        structural: %i[table_directory collection_integrity opentype_conformance],
        ots: %i[ots_compatibility],
        layout: %i[glyph_names cmap ot_layout naming_consistency],
        variable: %i[variable_font],
        hinting: %i[hinting],
        web: %i[ots_compatibility woff2_validation],
        spec: %i[opentype_conformance ot_head ot_hhea ot_maxp ot_os2
                 ot_name ot_post ot_kern ot_cff ot_glyf ot_layout
                 naming_consistency],
        per_table: OT_TABLE_CHECKS,
        fontspector: %i[sfnt_version unwanted_tables unwanted_aat_tables linegaps
                        os2_metrics_match_hhea integer_ppem_if_hinted
                        whitespace_glyphs whitespace_widths dsig no_mac_entries
                        control_chars name/trailing_spaces
                        name/no_copyright_on_description smart_dropout
                        name/char_restrictions
                        name/family_and_style_max_length mandatory_avar_table
                        varfont/unsupported_axes fvar_instance_ps_names
                        fvar_name_entries soft_hyphen rupee math_signs_width
                        cmap/format_12 no_vert_and_vrt2
                        colr_glyph_entry_with_no_layers
                        varfont/instances_in_order required_tables
                        name/italic_names mandatory_glyphs
                        empty_glyph_on_gid1_for_colrv0
                        typoascender_exceeds_Agrave gpos7
                        stylisticset_description
                        smallcaps_before_ligatures cjk_chws_feature
                        vtt_volt_data gpos_kerning_info
                        cjk_not_enough_glyphs unique_glyphnames
                        name/repeating_characters],
      }.freeze

      # @param profile [Symbol]
      # @return [Array<Class>] check classes for the profile
      def self.for(profile)
        codes = PROFILES[profile] || PROFILES[:default]
        codes.filter_map { |code| check_for(code) }
      end

      # @param code [Symbol]
      # @return [Class, nil] the check class
      def self.check_for(code)
        case code
        when :table_directory then Checks::TableDirectoryCheck
        when :glyph_names then Checks::GlyphNameCheck
        when :cmap then Checks::CmapCheck
        when :ots_compatibility then Checks::OtsCompatibilityCheck
        when :collection_integrity then Checks::CollectionIntegrityCheck
        when :variable_font then Checks::VariableFontCheck
        when :hinting then Checks::HintingCheck
        when :woff2_validation then Checks::Woff2ValidationCheck
        when :format_round_trip then Checks::FormatRoundTripCheck
        when :opentype_conformance then Checks::OpenTypeConformanceCheck
        when :naming_consistency then Checks::NamingConsistencyCheck
        when :ot_head then Checks::HeadCheck
        when :ot_hhea then Checks::HheaCheck
        when :ot_maxp then Checks::MaxpCheck
        when :ot_os2 then Checks::Os2Check
        when :ot_name then Checks::NameTableCheck
        when :ot_post then Checks::PostCheck
        when :ot_kern then Checks::KernCheck
        when :ot_cff then Checks::CffTableCheck
        when :ot_glyf then Checks::GlyfTableCheck
        when :ot_layout then Checks::LayoutTableCheck
        when :sfnt_version then Checks::SfntVersionCheck
        when :unwanted_tables then Checks::UnwantedTablesCheck
        when :unwanted_aat_tables then Checks::UnwantedAatTablesCheck
        when :linegaps then Checks::LinegapsCheck
        when :os2_metrics_match_hhea then Checks::Os2MetricsMatchHheaCheck
        when :integer_ppem_if_hinted then Checks::IntegerPpemIfHintedCheck
        when :whitespace_glyphs then Checks::WhitespaceGlyphsCheck
        when :whitespace_widths then Checks::WhitespaceWidthsCheck
        when :dsig then Checks::DsigCheck
        when :no_mac_entries then Checks::NoMacEntriesCheck
        when :control_chars then Checks::ControlCharsCheck
        when :"name/trailing_spaces" then Checks::NameTrailingSpacesCheck
        when :"name/no_copyright_on_description"
          Checks::NameNoCopyrightOnDescriptionCheck
        when :smart_dropout then Checks::SmartDropoutCheck
        when :"name/char_restrictions"
          Checks::NameCharRestrictionsCheck
        when :"name/family_and_style_max_length"
          Checks::NameFamilyAndStyleMaxLengthCheck
        when :mandatory_avar_table then Checks::MandatoryAvarTableCheck
        when :"varfont/unsupported_axes" then Checks::VarfontUnsupportedAxesCheck
        when :fvar_instance_ps_names then Checks::FvarInstancePsNamesCheck
        when :fvar_name_entries then Checks::FvarNameEntriesCheck
        when :soft_hyphen then Checks::SoftHyphenCheck
        when :rupee then Checks::RupeeCheck
        when :math_signs_width then Checks::MathSignsWidthCheck
        when :"cmap/format_12" then Checks::CmapFormat12Check
        when :no_vert_and_vrt2 then Checks::NoVertAndVrt2Check
        when :colr_glyph_entry_with_no_layers
          Checks::ColrGlyphEntryWithNoLayersCheck
        when :"varfont/instances_in_order"
          Checks::VarfontInstancesInOrderCheck
        when :required_tables then Checks::RequiredTablesCheck
        when :"name/italic_names" then Checks::NameItalicNamesCheck
        when :mandatory_glyphs then Checks::MandatoryGlyphsCheck
        when :empty_glyph_on_gid1_for_colrv0
          Checks::EmptyGlyphOnGid1ForColrV0Check
        when :typoascender_exceeds_Agrave
          Checks::TypoascenderExceedsAgraveCheck
        when :gpos7 then Checks::Gpos7Check
        when :stylisticset_description
          Checks::StylisticsetDescriptionCheck
        when :smallcaps_before_ligatures
          Checks::SmallcapsBeforeLigaturesCheck
        when :cjk_chws_feature then Checks::CjkChwsFeatureCheck
        when :vtt_volt_data then Checks::VttVoltDataCheck
        when :gpos_kerning_info then Checks::GposKerningInfoCheck
        when :cjk_not_enough_glyphs
          Checks::CjkNotEnoughGlyphsCheck
        when :unique_glyphnames then Checks::UniqueGlyphnamesCheck
        when :"name/repeating_characters"
          Checks::NameRepeatingCharactersCheck
        end
      end
    end
  end
end
