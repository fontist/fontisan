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
      autoload :ContextSkippedCheck,
               "fontisan/audit/checks/context_skipped_check"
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
      autoload :FamilyUniquenessFirst31CharactersCheck,
               "fontisan/audit/checks/family_uniqueness_first31_characters_check"
      autoload :FamilyVerticalMetricsCheck,
               "fontisan/audit/checks/family_vertical_metrics_check"
      autoload :FamilyWinAscentAndDescentCheck,
               "fontisan/audit/checks/family_win_ascent_and_descent_check"
      autoload :TypographicFamilyNameCheck,
               "fontisan/audit/checks/typographic_family_name_check"
      autoload :VarfontConsistentAxesCheck,
               "fontisan/audit/checks/varfont_consistent_axes_check"
      autoload :OpentypeStatItalAxisCheck,
               "fontisan/audit/checks/opentype_stat_ital_axis_check"
      autoload :OpentypeFamilyBoldItalicUniqueForNameid1Check,
               "fontisan/audit/checks/opentype_family_bold_italic_unique_for_nameid1_check"
      autoload :OpentypeFamilyConsistentFamilyNameCheck,
               "fontisan/audit/checks/opentype_family_consistent_family_name_check"
      autoload :OpentypeFamilyEqualFontVersionsCheck,
               "fontisan/audit/checks/opentype_family_equal_font_versions_check"
      autoload :OpentypeFamilyMax4FontsPerFamilyNameCheck,
               "fontisan/audit/checks/opentype_family_max4_fonts_per_family_name_check"
      autoload :OpentypeFamilyPanoseFamilytypeCheck,
               "fontisan/audit/checks/opentype_family_panose_familytype_check"
      autoload :OpentypeFamilyUnderlineThicknessCheck,
               "fontisan/audit/checks/opentype_family_underline_thickness_check"
      autoload :OpentypeFamilyUniqueNamesCheck,
               "fontisan/audit/checks/opentype_family_unique_names_check"
      autoload :OpentypeVarfontFamilyAxisRangesCheck,
               "fontisan/audit/checks/opentype_varfont_family_axis_ranges_check"
      autoload :GooglefontsArticleImagesCheck,
               "fontisan/audit/checks/googlefonts_article_images_check"
      autoload :GooglefontsAxesMatchCheck,
               "fontisan/audit/checks/googlefonts_axes_match_check"
      autoload :GooglefontsDescriptionBrokenLinksCheck,
               "fontisan/audit/checks/googlefonts_description_broken_links_check"
      autoload :GooglefontsDescriptionEofLinebreakCheck,
               "fontisan/audit/checks/googlefonts_description_eof_linebreak_check"
      autoload :GooglefontsDescriptionGitUrlCheck,
               "fontisan/audit/checks/googlefonts_description_git_url_check"
      autoload :GooglefontsDescriptionHasArticleCheck,
               "fontisan/audit/checks/googlefonts_description_has_article_check"
      autoload :GooglefontsDescriptionHasUnsupportedElementsCheck,
               "fontisan/audit/checks/googlefonts_description_has_unsupported_elements_check"
      autoload :GooglefontsDescriptionMinLengthCheck,
               "fontisan/audit/checks/googlefonts_description_min_length_check"
      autoload :GooglefontsDescriptionNoFreeWordCheck,
               "fontisan/audit/checks/googlefonts_description_no_free_word_check"
      autoload :GooglefontsDescriptionUrlsCheck,
               "fontisan/audit/checks/googlefonts_description_urls_check"
      autoload :GooglefontsDescriptionValidHtmlCheck,
               "fontisan/audit/checks/googlefonts_description_valid_html_check"
      autoload :GooglefontsFamilyEqualCodepointCoverageCheck,
               "fontisan/audit/checks/googlefonts_family_equal_codepoint_coverage_check"
      autoload :GooglefontsFamilyFileSizeCheck,
               "fontisan/audit/checks/googlefonts_family_file_size_check"
      autoload :GooglefontsFamilyHasLicenseCheck,
               "fontisan/audit/checks/googlefonts_family_has_license_check"
      autoload :GooglefontsFamilyItalicsHaveRomanCounterpartsCheck,
               "fontisan/audit/checks/googlefonts_family_italics_have_roman_counterparts_check"
      autoload :GooglefontsFamilyTnumHorizontalMetricsCheck,
               "fontisan/audit/checks/googlefonts_family_tnum_horizontal_metrics_check"
      autoload :GooglefontsFontCopyrightCheck,
               "fontisan/audit/checks/googlefonts_font_copyright_check"
      autoload :GooglefontsGlyphCoverageCheck,
               "fontisan/audit/checks/googlefonts_glyph_coverage_check"
      autoload :GooglefontsLicenseOflBodyTextCheck,
               "fontisan/audit/checks/googlefonts_license_ofl_body_text_check"
      autoload :GooglefontsLicenseOflCopyrightCheck,
               "fontisan/audit/checks/googlefonts_license_ofl_copyright_check"
      autoload :GooglefontsMetadataAxesCheck,
               "fontisan/audit/checks/googlefonts_metadata_axes_check"
      autoload :GooglefontsMetadataBrokenLinksCheck,
               "fontisan/audit/checks/googlefonts_metadata_broken_links_check"
      autoload :GooglefontsMetadataCanRenderSamplesCheck,
               "fontisan/audit/checks/googlefonts_metadata_can_render_samples_check"
      autoload :GooglefontsMetadataCategoryCheck,
               "fontisan/audit/checks/googlefonts_metadata_category_check"
      autoload :GooglefontsMetadataConsistentRepoUrlsCheck,
               "fontisan/audit/checks/googlefonts_metadata_consistent_repo_urls_check"
      autoload :GooglefontsMetadataConsistentWithFontsCheck,
               "fontisan/audit/checks/googlefonts_metadata_consistent_with_fonts_check"
      autoload :GooglefontsMetadataCopyrightCheck,
               "fontisan/audit/checks/googlefonts_metadata_copyright_check"
      autoload :GooglefontsMetadataDesignerProfilesCheck,
               "fontisan/audit/checks/googlefonts_metadata_designer_profiles_check"
      autoload :GooglefontsMetadataEscapedStringsCheck,
               "fontisan/audit/checks/googlefonts_metadata_escaped_strings_check"
      autoload :GooglefontsMetadataFamilyDirectoryNameCheck,
               "fontisan/audit/checks/googlefonts_metadata_family_directory_name_check"
      autoload :GooglefontsMetadataFamilynameCheck,
               "fontisan/audit/checks/googlefonts_metadata_familyname_check"
      autoload :GooglefontsMetadataHasRegularCheck,
               "fontisan/audit/checks/googlefonts_metadata_has_regular_check"
      autoload :GooglefontsMetadataLicenseCheck,
               "fontisan/audit/checks/googlefonts_metadata_license_check"
      autoload :GooglefontsMetadataPrimaryScriptCheck,
               "fontisan/audit/checks/googlefonts_metadata_primary_script_check"
      autoload :GooglefontsMetadataRegularIs400Check,
               "fontisan/audit/checks/googlefonts_metadata_regular_is400_check"
      autoload :GooglefontsMetadataReservedFontNameCheck,
               "fontisan/audit/checks/googlefonts_metadata_reserved_font_name_check"
      autoload :GooglefontsMetadataSubsetsCorrectCheck,
               "fontisan/audit/checks/googlefonts_metadata_subsets_correct_check"
      autoload :GooglefontsMetadataUnreachableSubsettingCheck,
               "fontisan/audit/checks/googlefonts_metadata_unreachable_subsetting_check"
      autoload :GooglefontsMetadataValidPrimaryScriptLanguageCheck,
               "fontisan/audit/checks/googlefonts_metadata_valid_primary_script_language_check"
      autoload :GooglefontsMetadataValidateCheck,
               "fontisan/audit/checks/googlefonts_metadata_validate_check"
      autoload :GooglefontsMetadataWeightclassCheck,
               "fontisan/audit/checks/googlefonts_metadata_weightclass_check"
      autoload :GooglefontsRepoAsciiFilenamesCheck,
               "fontisan/audit/checks/googlefonts_repo_ascii_filenames_check"
      autoload :GooglefontsRepoVfHasStaticFontsCheck,
               "fontisan/audit/checks/googlefonts_repo_vf_has_static_fonts_check"
      autoload :GooglefontsTofuCheck,
               "fontisan/audit/checks/googlefonts_tofu_check"
      autoload :OutlineAlignmentMissCheck,
               "fontisan/audit/checks/outline_alignment_miss_check"
      autoload :OutlineColinearVectorsCheck,
               "fontisan/audit/checks/outline_colinear_vectors_check"
      autoload :OutlineDirectionCheck,
               "fontisan/audit/checks/outline_direction_check"
      autoload :OutlineJaggySegmentsCheck,
               "fontisan/audit/checks/outline_jaggy_segments_check"
      autoload :OutlineSemiVerticalCheck,
               "fontisan/audit/checks/outline_semi_vertical_check"
      autoload :OutlineShortSegmentsCheck,
               "fontisan/audit/checks/outline_short_segments_check"
      autoload :OverlappingPathSegmentsCheck,
               "fontisan/audit/checks/overlapping_path_segments_check"
      autoload :MissingSmallCapsGlyphsCheck,
               "fontisan/audit/checks/missing_small_caps_glyphs_check"
      autoload :OverlapsBitCheck,
               "fontisan/audit/checks/overlaps_bit_check"
      autoload :UnreachableGlyphsCheck,
               "fontisan/audit/checks/unreachable_glyphs_check"
      autoload :ArabicHighHamzaCheck,
               "fontisan/audit/checks/arabic_high_hamza_check"
      autoload :CaseMappingCheck,
               "fontisan/audit/checks/case_mapping_check"
      autoload :DottedCircleCheck,
               "fontisan/audit/checks/dotted_circle_check"
      autoload :OpentypeFsselectionCheck,
               "fontisan/audit/checks/opentype_fsselection_check"
      autoload :OpentypeItalicAngleCheck,
               "fontisan/audit/checks/opentype_italic_angle_check"
      autoload :OpentypeMacStyleCheck,
               "fontisan/audit/checks/opentype_mac_style_check"
      autoload :OpentypeSlantDirectionCheck,
               "fontisan/audit/checks/opentype_slant_direction_check"
      autoload :AdobefontsStatStringsCheck,
               "fontisan/audit/checks/adobefonts_stat_strings_check"
      autoload :GooglefontsStatAxisregistryCheck,
               "fontisan/audit/checks/googlefonts_stat_axisregistry_check"
      autoload :GooglefontsStatCompulsoryAxisValuesCheck,
               "fontisan/audit/checks/googlefonts_stat_compulsory_axis_values_check"
      autoload :GooglefontsMetadataValidNameid25Check,
               "fontisan/audit/checks/googlefonts_metadata_valid_nameid25_check"
      autoload :GooglefontsFvarInstancesCheck,
               "fontisan/audit/checks/googlefonts_fvar_instances_check"
      autoload :GooglefontsWeightclassCheck,
               "fontisan/audit/checks/googlefonts_weightclass_check"
      autoload :SuspiciousSidebearingsCheck,
               "fontisan/audit/checks/suspicious_sidebearings_check"
      autoload :TabularKerningCheck,
               "fontisan/audit/checks/tabular_kerning_check"
      autoload :HintingImpactCheck,
               "fontisan/audit/checks/hinting_impact_check"
      autoload :FreetypeRasterizerCheck,
               "fontisan/audit/checks/freetype_rasterizer_check"
      autoload :InterpolationIssuesCheck,
               "fontisan/audit/checks/interpolation_issues_check"
      autoload :VarfontDuplexedAxisReflowCheck,
               "fontisan/audit/checks/varfont_duplexed_axis_reflow_check"
      autoload :GooglefontsCjkVerticalMetricsCheck,
               "fontisan/audit/checks/googlefonts_cjk_vertical_metrics_check"
      autoload :GooglefontsCjkVerticalMetricsRegressionsCheck,
               "fontisan/audit/checks/googlefonts_cjk_vertical_metrics_regressions_check"
      autoload :GooglefontsVerticalMetricsRegressionsCheck,
               "fontisan/audit/checks/googlefonts_vertical_metrics_regressions_check"
      autoload :SoftDottedCheck,
               "fontisan/audit/checks/soft_dotted_check"
      autoload :GooglefontsRenderOwnNameCheck,
               "fontisan/audit/checks/googlefonts_render_own_name_check"
      autoload :GooglefontsFontNamesCheck,
               "fontisan/audit/checks/googlefonts_font_names_check"
      autoload :GooglefontsAxisregistryFvarAxisDefaultsCheck,
               "fontisan/audit/checks/googlefonts_axisregistry_fvar_axis_defaults_check"
      autoload :GooglefontsAxisregistryFvarAxisRangesCheck,
               "fontisan/audit/checks/googlefonts_axisregistry_fvar_axis_ranges_check"
      autoload :ShapingForbiddenCheck,
               "fontisan/audit/checks/shaping_forbidden_check"
      autoload :ShapingRegressionCheck,
               "fontisan/audit/checks/shaping_regression_check"
      autoload :GooglefontsGlyphsetsShapeLanguagesCheck,
               "fontisan/audit/checks/googlefonts_glyphsets_shape_languages_check"
      autoload :GooglefontsVersionBumpCheck,
               "fontisan/audit/checks/googlefonts_version_bump_check"
      autoload :GooglefontsRepoDirnameMatchesNameid1Check,
               "fontisan/audit/checks/googlefonts_repo_dirname_matches_nameid_1_check"
      autoload :GooglefontsCanonicalFilenameCheck,
               "fontisan/audit/checks/googlefonts_canonical_filename_check"
    end
  end
end
