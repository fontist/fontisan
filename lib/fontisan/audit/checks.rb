# frozen_string_literal: true

require "lutaml/model"

module Fontisan
  module Audit
    # Individual audit check implementations. Each is a standalone class
    # under {Audit::Check} that implements `.call(font)` and `.code`.
    #
    # Adding a new check = one file + one autoload entry here. No edits
    # to {CheckRegistry} or {AuditCommand} required (Open/Closed).
    module Checks
      autoload :TableDirectoryCheck, "fontisan/audit/checks/table_directory_check"
      autoload :GlyphNameCheck, "fontisan/audit/checks/glyph_name_check"
      autoload :CmapCheck, "fontisan/audit/checks/cmap_check"
      autoload :OtsCompatibilityCheck,
               "fontisan/audit/checks/ots_compatibility_check"
      autoload :CollectionIntegrityCheck,
               "fontisan/audit/checks/collection_integrity_check"
      autoload :VariableFontCheck, "fontisan/audit/checks/variable_font_check"
      autoload :HintingCheck, "fontisan/audit/checks/hinting_check"
      autoload :HintingBytecodeCheck,
               "fontisan/audit/checks/hinting_bytecode_check"
      autoload :Woff2ValidationCheck,
               "fontisan/audit/checks/woff2_validation_check"
      autoload :FormatRoundTripCheck,
               "fontisan/audit/checks/format_round_trip_check"
      autoload :OpenTypeConformanceCheck,
               "fontisan/audit/checks/opentype_conformance_check"
      autoload :HeadCheck, "fontisan/audit/checks/head_check"
      autoload :HheaCheck, "fontisan/audit/checks/hhea_check"
      autoload :MaxpCheck, "fontisan/audit/checks/maxp_check"
      autoload :Os2Check, "fontisan/audit/checks/os2_check"
      autoload :NameTableCheck, "fontisan/audit/checks/name_table_check"
      autoload :PostCheck, "fontisan/audit/checks/post_check"
      autoload :KernCheck, "fontisan/audit/checks/kern_check"
      autoload :CffTableCheck, "fontisan/audit/checks/cff_table_check"
      autoload :GlyfTableCheck, "fontisan/audit/checks/glyf_table_check"
      autoload :LayoutTableCheck, "fontisan/audit/checks/layout_table_check"
      autoload :NamingConsistencyCheck,
               "fontisan/audit/checks/naming_consistency_check"
      autoload :SfntVersionCheck, "fontisan/audit/checks/sfnt_version_check"
      autoload :UnwantedTablesCheck,
               "fontisan/audit/checks/unwanted_tables_check"
      autoload :UnwantedAatTablesCheck,
               "fontisan/audit/checks/unwanted_aat_tables_check"
      autoload :LinegapsCheck, "fontisan/audit/checks/linegaps_check"
      autoload :Os2MetricsMatchHheaCheck,
               "fontisan/audit/checks/os2_metrics_match_hhea_check"
      autoload :IntegerPpemIfHintedCheck,
               "fontisan/audit/checks/integer_ppem_if_hinted_check"
      autoload :WhitespaceGlyphsCheck,
               "fontisan/audit/checks/whitespace_glyphs_check"
      autoload :WhitespaceWidthsCheck,
               "fontisan/audit/checks/whitespace_widths_check"
      autoload :DsigCheck, "fontisan/audit/checks/dsig_check"
      autoload :NoMacEntriesCheck, "fontisan/audit/checks/no_mac_entries_check"
      autoload :ControlCharsCheck, "fontisan/audit/checks/control_chars_check"
      autoload :NameTrailingSpacesCheck,
               "fontisan/audit/checks/name_trailing_spaces_check"
      autoload :NameNoCopyrightOnDescriptionCheck,
               "fontisan/audit/checks/name_no_copyright_on_description_check"
      autoload :SmartDropoutCheck,
               "fontisan/audit/checks/smart_dropout_check"
      autoload :NameCharRestrictionsCheck,
               "fontisan/audit/checks/name_char_restrictions_check"
      autoload :NameFamilyAndStyleMaxLengthCheck,
               "fontisan/audit/checks/name_family_and_style_max_length_check"
      autoload :MandatoryAvarTableCheck,
               "fontisan/audit/checks/mandatory_avar_table_check"
      autoload :VarfontUnsupportedAxesCheck,
               "fontisan/audit/checks/varfont_unsupported_axes_check"
      autoload :FvarInstancePsNamesCheck,
               "fontisan/audit/checks/fvar_instance_ps_names_check"
      autoload :FvarNameEntriesCheck,
               "fontisan/audit/checks/fvar_name_entries_check"
      autoload :SoftHyphenCheck, "fontisan/audit/checks/soft_hyphen_check"
      autoload :RupeeCheck, "fontisan/audit/checks/rupee_check"
      autoload :MathSignsWidthCheck,
               "fontisan/audit/checks/math_signs_width_check"
      autoload :CmapFormat12Check, "fontisan/audit/checks/cmap_format_12_check"
      autoload :NoVertAndVrt2Check,
               "fontisan/audit/checks/no_vert_and_vrt2_check"
      autoload :ColrGlyphEntryWithNoLayersCheck,
               "fontisan/audit/checks/colr_glyph_entry_with_no_layers_check"
      autoload :VarfontInstancesInOrderCheck,
               "fontisan/audit/checks/varfont_instances_in_order_check"
      autoload :RequiredTablesCheck,
               "fontisan/audit/checks/required_tables_check"
      autoload :NameItalicNamesCheck,
               "fontisan/audit/checks/name_italic_names_check"
      autoload :MandatoryGlyphsCheck,
               "fontisan/audit/checks/mandatory_glyphs_check"
      autoload :EmptyGlyphOnGid1ForColrV0Check,
               "fontisan/audit/checks/empty_glyph_on_gid1_for_colrv0_check"
      autoload :TypoascenderExceedsAgraveCheck,
               "fontisan/audit/checks/typoascender_exceeds_agrave_check"
      autoload :Gpos7Check, "fontisan/audit/checks/gpos7_check"
      autoload :StylisticsetDescriptionCheck,
               "fontisan/audit/checks/stylisticset_description_check"
      autoload :SmallcapsBeforeLigaturesCheck,
               "fontisan/audit/checks/smallcaps_before_ligatures_check"
      autoload :CjkChwsFeatureCheck,
               "fontisan/audit/checks/cjk_chws_feature_check"
      autoload :VttVoltDataCheck,
               "fontisan/audit/checks/vtt_volt_data_check"
      autoload :GposKerningInfoCheck,
               "fontisan/audit/checks/gpos_kerning_info_check"
      autoload :CjkNotEnoughGlyphsCheck,
               "fontisan/audit/checks/cjk_not_enough_glyphs_check"
      autoload :UniqueGlyphnamesCheck,
               "fontisan/audit/checks/unique_glyphnames_check"
      autoload :NameRepeatingCharactersCheck,
               "fontisan/audit/checks/name_repeating_characters_check"
      autoload :OpentypeUnitsperemCheck,
               "fontisan/audit/checks/opentype_unitsperem_check"
      autoload :OpentypePostTableVersionCheck,
               "fontisan/audit/checks/opentype_post_table_version_check"
      autoload :OpentypeLayoutValidFeatureTagsCheck,
               "fontisan/audit/checks/opentype_layout_valid_feature_tags_check"
      autoload :OpentypeLayoutValidScriptTagsCheck,
               "fontisan/audit/checks/opentype_layout_valid_script_tags_check"
      autoload :OpentypeLayoutValidLanguageTagsCheck,
               "fontisan/audit/checks/opentype_layout_valid_language_tags_check"
      autoload :OpentypePostscriptNameCheck,
               "fontisan/audit/checks/opentype_postscript_name_check"
      autoload :OpentypeLocaMaxpNumGlyphsCheck,
               "fontisan/audit/checks/opentype_loca_maxp_num_glyphs_check"
      autoload :OpentypeMaxadvancewidthCheck,
               "fontisan/audit/checks/opentype_maxadvancewidth_check"
      autoload :OpentypeMaxpVersionCheck,
               "fontisan/audit/checks/opentype_maxp_version_check"
      autoload :OpentypeNameEmptyRecordsCheck,
               "fontisan/audit/checks/opentype_name_empty_records_check"
      autoload :OpentypeNamePostscriptNameConsistencyCheck,
               "fontisan/audit/checks/opentype_name_postscript_name_consistency_check"
      autoload :OpentypeNameMatchFamilynameFullfontCheck,
               "fontisan/audit/checks/opentype_name_match_familyname_fullfont_check"
      autoload :OpentypeFsselectionWwsCheck,
               "fontisan/audit/checks/opentype_fsselection_wws_check"
      autoload :OpentypeWeightClassFvarCheck,
               "fontisan/audit/checks/opentype_weight_class_fvar_check"
      autoload :OpentypeCodePagesCheck,
               "fontisan/audit/checks/opentype_code_pages_check"
      autoload :OpentypeVarfontSameSizeInstanceRecordsCheck,
               "fontisan/audit/checks/opentype_varfont_same_size_instance_records_check"
      autoload :OpentypeFvarValidRangeCheck,
               "fontisan/audit/checks/opentype_fvar_valid_range_check"
      autoload :OpentypeFvarRegisteredAxisTagsCheck,
               "fontisan/audit/checks/opentype_fvar_registered_axis_tags_check"
      autoload :OpentypeCaretSlopeCheck,
               "fontisan/audit/checks/opentype_caret_slope_check"
      autoload :OpentypeXavgcharwidthCheck,
               "fontisan/audit/checks/opentype_xavgcharwidth_check"
      autoload :OpentypeFvarAxisRangesCorrectCheck,
               "fontisan/audit/checks/opentype_fvar_axis_ranges_correct_check"
      autoload :OpentypeFvarRegularCoordsCorrectCheck,
               "fontisan/audit/checks/opentype_fvar_regular_coords_correct_check"
      autoload :OpentypeFontVersionCheck,
               "fontisan/audit/checks/opentype_font_version_check"
      autoload :OpentypeVarfontFoundryDefinedTagNameCheck,
               "fontisan/audit/checks/opentype_varfont_foundry_defined_tag_name_check"
      autoload :OpentypeVarfontDistinctInstanceRecordsCheck,
               "fontisan/audit/checks/opentype_varfont_distinct_instance_records_check"
      autoload :OpentypeVarfontValidNameidsCheck,
               "fontisan/audit/checks/opentype_varfont_valid_nameids_check"
      autoload :OpentypeVarfontValidDefaultInstanceNameidsCheck,
               "fontisan/audit/checks/opentype_varfont_valid_default_instance_nameids_check"
      autoload :OpentypeVarfontStatAxisRecordForEachAxisCheck,
               "fontisan/audit/checks/opentype_varfont_stat_axis_record_for_each_axis_check"
      autoload :OpentypeFamilyNamingRecommendationsCheck,
               "fontisan/audit/checks/opentype_family_naming_recommendations_check"
      autoload :OpentypeGlyfUnusedDataCheck,
               "fontisan/audit/checks/opentype_glyf_unused_data_check"
      autoload :OpentypeVendorIdCheck,
               "fontisan/audit/checks/opentype_vendor_id_check"
      autoload :OpentypeGdefSpacingMarksCheck,
               "fontisan/audit/checks/opentype_gdef_spacing_marks_check"
      autoload :UniversalArabicSpacingSymbolsCheck,
               "fontisan/audit/checks/universal_arabic_spacing_symbols_check"
      autoload :UniversalLegacyAccentsCheck,
               "fontisan/audit/checks/universal_legacy_accents_check"
      autoload :UniversalLigatureCaretsCheck,
               "fontisan/audit/checks/universal_ligature_carets_check"
      autoload :UniversalColorCpalBrightnessCheck,
               "fontisan/audit/checks/universal_color_cpal_brightness_check"
      autoload :UniversalRequiredNameIdsCheck,
               "fontisan/audit/checks/universal_required_name_ids_check"
      autoload :UniversalHasGlyphsCheck,
               "fontisan/audit/checks/universal_has_glyphs_check"
      autoload :UniversalHasUnicodesCheck,
               "fontisan/audit/checks/universal_has_unicodes_check"
      autoload :UniversalHasFeaturesCheck,
               "fontisan/audit/checks/universal_has_features_check"
      autoload :UniversalFileSizeCheck,
               "fontisan/audit/checks/universal_file_size_check"
      autoload :UniversalFieldValuesCheck,
               "fontisan/audit/checks/universal_field_values_check"
      autoload :UniversalFontdataNamecheckCheck,
               "fontisan/audit/checks/universal_fontdata_namecheck_check"
      autoload :GooglefontsNameFamilynameFirstCharCheck,
               "fontisan/audit/checks/googlefonts_name_familyname_first_char_check"
      autoload :GooglefontsNameDescriptionMaxLengthCheck,
               "fontisan/audit/checks/googlefonts_name_description_max_length_check"
      autoload :GooglefontsNameVersionFormatCheck,
               "fontisan/audit/checks/googlefonts_name_version_format_check"
      autoload :GooglefontsNameLineBreaksCheck,
               "fontisan/audit/checks/googlefonts_name_line_breaks_check"
      autoload :GooglefontsNameRfnCheck,
               "fontisan/audit/checks/googlefonts_name_rfn_check"
      autoload :GooglefontsNameIllegalParticlesCheck,
               "fontisan/audit/checks/googlefonts_name_illegal_particles_check"
      autoload :GooglefontsSeparatorGlyphsCheck,
               "fontisan/audit/checks/googlefonts_separator_glyphs_check"
      autoload :GooglefontsVarfontHasHvarCheck,
               "fontisan/audit/checks/googlefonts_varfont_has_hvar_check"
      autoload :GooglefontsVarfontSlntNeedsItalicCheck,
               "fontisan/audit/checks/googlefonts_varfont_slnt_needs_italic_check"
      autoload :GooglefontsFstypeCheck,
               "fontisan/audit/checks/googlefonts_fstype_check"
      autoload :GooglefontsUnitsperemCheck,
               "fontisan/audit/checks/googlefonts_unitsperem_check"
      autoload :GooglefontsUseTypoMetricsCheck,
               "fontisan/audit/checks/googlefonts_use_typo_metrics_check"
      autoload :GooglefontsNoObliqueBitCheck,
               "fontisan/audit/checks/googlefonts_no_oblique_bit_check"
      autoload :GooglefontsColorFontsCheck,
               "fontisan/audit/checks/googlefonts_color_fonts_check"
      autoload :GooglefontsHasTtfautohintParamsCheck,
               "fontisan/audit/checks/googlefonts_has_ttfautohint_params_check"
      autoload :GooglefontsParametricAxesHiddenCheck,
               "fontisan/audit/checks/googlefonts_parametric_axes_hidden_check"
      autoload :StatInStaticsCheck,
               "fontisan/audit/checks/stat_in_statics_check"
      autoload :WhitespaceInkCheck,
               "fontisan/audit/checks/whitespace_ink_check"
      autoload :NestedComponentsCheck,
               "fontisan/audit/checks/nested_components_check"
      autoload :TransformedComponentsCheck,
               "fontisan/audit/checks/transformed_components_check"
      autoload :OpentypeGdefMarkCharsCheck,
               "fontisan/audit/checks/opentype_gdef_mark_chars_check"
      autoload :OpentypeGdefNonMarkCharsCheck,
               "fontisan/audit/checks/opentype_gdef_non_mark_chars_check"
      autoload :OpentypeGlyfNonTransformedDuplicateComponentsCheck,
               "fontisan/audit/checks/opentype_glyf_non_transformed_duplicate_components_check"
      autoload :OpentypePointsOutOfBoundsCheck,
               "fontisan/audit/checks/opentype_points_out_of_bounds_check"
      autoload :OpentypeHmtxCffNumGlyphsCheck,
               "fontisan/audit/checks/opentype_hmtx_cff_num_glyphs_check"
      autoload :OpentypeNamePostscriptVsCffCheck,
               "fontisan/audit/checks/opentype_name_postscript_vs_cff_check"
      autoload :GooglefontsGaspCheck,
               "fontisan/audit/checks/googlefonts_gasp_check"
      autoload :GooglefontsOldTtfautohintCheck,
               "fontisan/audit/checks/googlefonts_old_ttfautohint_check"
      autoload :GooglefontsNameLicenseUrlCheck,
               "fontisan/audit/checks/googlefonts_name_license_url_check"
      autoload :GooglefontsVendorIdCheck,
               "fontisan/audit/checks/googlefonts_vendor_id_check"
      autoload :GooglefontsFamilyNameComplianceCheck,
               "fontisan/audit/checks/googlefonts_family_name_compliance_check"
      autoload :GooglefontsNameMandatoryEntriesCheck,
               "fontisan/audit/checks/googlefonts_name_mandatory_entries_check"
      autoload :ValidGlyphnamesCheck,
               "fontisan/audit/checks/valid_glyphnames_check"
      autoload :EmptyLettersCheck,
               "fontisan/audit/checks/empty_letters_check"
      autoload :BaseHasWidthCheck,
               "fontisan/audit/checks/base_has_width_check"
      autoload :AltCaronCheck,
               "fontisan/audit/checks/alt_caron_check"
      autoload :ContourCountCheck,
               "fontisan/audit/checks/contour_count_check"
      autoload :OpentypeMonospaceCheck,
               "fontisan/audit/checks/opentype_monospace_check"
      autoload :StatStringsCheck,
               "fontisan/audit/checks/stat_strings_check"
      autoload :GooglefontsStatAxisOrderCheck,
               "fontisan/audit/checks/googlefonts_stat_axis_order_check"
      autoload :GooglefontsStatOpszNotElidedCheck,
               "fontisan/audit/checks/googlefonts_stat_opsz_not_elided_check"
      autoload :GooglefontsVerticalMetricsCheck,
               "fontisan/audit/checks/googlefonts_vertical_metrics_check"
      autoload :GooglefontsNameLicenseCheck,
               "fontisan/audit/checks/googlefonts_name_license_check"
      autoload :GooglefontsMetaScriptLangTagsCheck,
               "fontisan/audit/checks/googlefonts_meta_script_lang_tags_check"
      autoload :StrictSpecCheck,
               "fontisan/audit/checks/strict_spec_check"
    end
  end
end
