# frozen_string_literal: true

module Fontisan
  module Audit
    # Code -> check class registry for the audit checks. The named check sets
    # are the unified validation profiles (`Fontisan::Validation::Runner`):
    # `for(profile)` returns the check classes a profile's `check`
    # requirements name.
    #
    # @example A profile's checks
    #   CheckRegistry.for(:default)  # => [TableDirectoryCheck, ...]
    #
    # @example A check by code
    #   CheckRegistry.check_for(:ots_compatibility) # => OtsCompatibilityCheck
    class CheckRegistry
      # The check classes of validation profile `profile` (an unknown name
      # falls back to `default`, as before).
      #
      # @param profile [Symbol, String]
      # @return [Array<Class>]
      def self.for(profile)
        name = profile.to_s
        name = "default" unless Validation::Runner.profile?(name)
        Validation::Runner.requirements_for(name)
          .grep(Validation::Requirements::CheckRequirement)
          .filter_map { |req| check_for(req.check) }
      end

      # @param code [Symbol, String]
      # @return [Class, nil] the check class
      # rubocop:disable-next Metrics/MethodLength -- one branch per registered check
      def self.check_for(code)
        code = code.to_sym if code.is_a?(String)
        case code
        when :table_directory then Checks::TableDirectoryCheck
        when :glyph_names then Checks::GlyphNameCheck
        when :cmap then Checks::CmapCheck
        when :ots_compatibility then Checks::OtsCompatibilityCheck
        when :collection_integrity then Checks::CollectionIntegrityCheck
        when :variable_font then Checks::VariableFontCheck
        when :hinting then Checks::HintingCheck
        when :hinting_bytecode then Checks::HintingBytecodeCheck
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
        when :"opentype/unitsperem"
          Checks::OpentypeUnitsperemCheck
        when :"opentype/post_table_version"
          Checks::OpentypePostTableVersionCheck
        when :"opentype/layout_valid_feature_tags"
          Checks::OpentypeLayoutValidFeatureTagsCheck
        when :"opentype/layout_valid_script_tags"
          Checks::OpentypeLayoutValidScriptTagsCheck
        when :"opentype/layout_valid_language_tags"
          Checks::OpentypeLayoutValidLanguageTagsCheck
        when :"opentype/postscript_name"
          Checks::OpentypePostscriptNameCheck
        when :"opentype/loca/maxp_num_glyphs"
          Checks::OpentypeLocaMaxpNumGlyphsCheck
        when :"opentype/maxadvancewidth"
          Checks::OpentypeMaxadvancewidthCheck
        when :"opentype/maxp_version"
          Checks::OpentypeMaxpVersionCheck
        when :"opentype/name/empty_records"
          Checks::OpentypeNameEmptyRecordsCheck
        when :"opentype/name/postscript_name_consistency"
          Checks::OpentypeNamePostscriptNameConsistencyCheck
        when :"opentype/name/match_familyname_fullfont"
          Checks::OpentypeNameMatchFamilynameFullfontCheck
        when :"opentype/fsselection_wws"
          Checks::OpentypeFsselectionWwsCheck
        when :"opentype/weight_class_fvar"
          Checks::OpentypeWeightClassFvarCheck
        when :"opentype/code_pages"
          Checks::OpentypeCodePagesCheck
        when :"opentype/varfont/same_size_instance_records"
          Checks::OpentypeVarfontSameSizeInstanceRecordsCheck
        when :"opentype/fvar/valid_range"
          Checks::OpentypeFvarValidRangeCheck
        when :"opentype/fvar/registered_axis_tags"
          Checks::OpentypeFvarRegisteredAxisTagsCheck
        when :"opentype/caret_slope"
          Checks::OpentypeCaretSlopeCheck
        when :"opentype/xavgcharwidth"
          Checks::OpentypeXavgcharwidthCheck
        when :"opentype/fvar/axis_ranges_correct"
          Checks::OpentypeFvarAxisRangesCorrectCheck
        when :"opentype/fvar/regular_coords_correct"
          Checks::OpentypeFvarRegularCoordsCorrectCheck
        when :"opentype/font_version"
          Checks::OpentypeFontVersionCheck
        when :"opentype/varfont/foundry_defined_tag_name"
          Checks::OpentypeVarfontFoundryDefinedTagNameCheck
        when :"opentype/varfont/distinct_instance_records"
          Checks::OpentypeVarfontDistinctInstanceRecordsCheck
        when :"opentype/varfont/valid_nameids"
          Checks::OpentypeVarfontValidNameidsCheck
        when :"opentype/varfont/valid_default_instance_nameids"
          Checks::OpentypeVarfontValidDefaultInstanceNameidsCheck
        when :"opentype/varfont/STAT_axis_record_for_each_axis"
          Checks::OpentypeVarfontStatAxisRecordForEachAxisCheck
        when :"opentype/family_naming_recommendations"
          Checks::OpentypeFamilyNamingRecommendationsCheck
        when :"opentype/glyf_unused_data"
          Checks::OpentypeGlyfUnusedDataCheck
        when :"opentype/vendor_id"
          Checks::OpentypeVendorIdCheck
        when :"opentype/GDEF_spacing_marks"
          Checks::OpentypeGdefSpacingMarksCheck
        when :arabic_spacing_symbols
          Checks::UniversalArabicSpacingSymbolsCheck
        when :legacy_accents
          Checks::UniversalLegacyAccentsCheck
        when :ligature_carets
          Checks::UniversalLigatureCaretsCheck
        when :color_cpal_brightness
          Checks::UniversalColorCpalBrightnessCheck
        when :"universal/required_name_ids"
          Checks::UniversalRequiredNameIdsCheck
        when :has_glyphs then Checks::UniversalHasGlyphsCheck
        when :has_unicodes then Checks::UniversalHasUnicodesCheck
        when :has_features then Checks::UniversalHasFeaturesCheck
        when :file_size then Checks::UniversalFileSizeCheck
        when :field_values then Checks::UniversalFieldValuesCheck
        when :fontdata_namecheck
          Checks::UniversalFontdataNamecheckCheck
        when :"googlefonts/name/familyname_first_char"
          Checks::GooglefontsNameFamilynameFirstCharCheck
        when :"googlefonts/name/description_max_length"
          Checks::GooglefontsNameDescriptionMaxLengthCheck
        when :"googlefonts/name/version_format"
          Checks::GooglefontsNameVersionFormatCheck
        when :"googlefonts/name/line_breaks"
          Checks::GooglefontsNameLineBreaksCheck
        when :"googlefonts/name/rfn"
          Checks::GooglefontsNameRfnCheck
        when :"googlefonts/name/illegal_particles"
          Checks::GooglefontsNameIllegalParticlesCheck
        when :"googlefonts/separator_glyphs"
          Checks::GooglefontsSeparatorGlyphsCheck
        when :"googlefonts/varfont/has_HVAR"
          Checks::GooglefontsVarfontHasHvarCheck
        when :"googlefonts/varfont/slnt_needs_italic"
          Checks::GooglefontsVarfontSlntNeedsItalicCheck
        when :"googlefonts/fstype"
          Checks::GooglefontsFstypeCheck
        when :"googlefonts/unitsperem"
          Checks::GooglefontsUnitsperemCheck
        when :"googlefonts/use_typo_metrics"
          Checks::GooglefontsUseTypoMetricsCheck
        when :"googlefonts/no_oblique_bit"
          Checks::GooglefontsNoObliqueBitCheck
        when :"googlefonts/color_fonts"
          Checks::GooglefontsColorFontsCheck
        when :"googlefonts/has_ttfautohint_params"
          Checks::GooglefontsHasTtfautohintParamsCheck
        when :"googlefonts/parametric_axes_hidden"
          Checks::GooglefontsParametricAxesHiddenCheck
        when :STAT_in_statics
          Checks::StatInStaticsCheck
        when :whitespace_ink
          Checks::WhitespaceInkCheck
        when :nested_components
          Checks::NestedComponentsCheck
        when :transformed_components
          Checks::TransformedComponentsCheck
        when :"opentype/GDEF_mark_chars"
          Checks::OpentypeGdefMarkCharsCheck
        when :"opentype/GDEF_non_mark_chars"
          Checks::OpentypeGdefNonMarkCharsCheck
        when :"opentype/glyf_non_transformed_duplicate_components"
          Checks::OpentypeGlyfNonTransformedDuplicateComponentsCheck
        when :"opentype/points_out_of_bounds"
          Checks::OpentypePointsOutOfBoundsCheck
        when :"opentype/hmtx_cff_num_glyphs"
          Checks::OpentypeHmtxCffNumGlyphsCheck
        when :"opentype/name/postscript_vs_cff"
          Checks::OpentypeNamePostscriptVsCffCheck
        when :"googlefonts/gasp"
          Checks::GooglefontsGaspCheck
        when :"googlefonts/old_ttfautohint"
          Checks::GooglefontsOldTtfautohintCheck
        when :"googlefonts/name/license_url"
          Checks::GooglefontsNameLicenseUrlCheck
        when :"googlefonts/vendor_id"
          Checks::GooglefontsVendorIdCheck
        when :"googlefonts/family_name_compliance"
          Checks::GooglefontsFamilyNameComplianceCheck
        when :"googlefonts/name/mandatory_entries"
          Checks::GooglefontsNameMandatoryEntriesCheck
        when :valid_glyphnames
          Checks::ValidGlyphnamesCheck
        when :empty_letters
          Checks::EmptyLettersCheck
        when :base_has_width
          Checks::BaseHasWidthCheck
        when :alt_caron
          Checks::AltCaronCheck
        when :contour_count
          Checks::ContourCountCheck
        when :"opentype/monospace"
          Checks::OpentypeMonospaceCheck
        when :STAT_strings
          Checks::StatStringsCheck
        when :"googlefonts/STAT/axis_order"
          Checks::GooglefontsStatAxisOrderCheck
        when :"googlefonts/STAT/opsz_not_elided"
          Checks::GooglefontsStatOpszNotElidedCheck
        when :"googlefonts/vertical_metrics"
          Checks::GooglefontsVerticalMetricsCheck
        when :"googlefonts/name/license"
          Checks::GooglefontsNameLicenseCheck
        when :"googlefonts/meta/script_lang_tags"
          Checks::GooglefontsMetaScriptLangTagsCheck
        when :strict_spec
          Checks::StrictSpecCheck
        when :"family/uniqueness_first_31_characters"
          Checks::FamilyUniquenessFirst31CharactersCheck
        when :"family/vertical_metrics"
          Checks::FamilyVerticalMetricsCheck
        when :"family/win_ascent_and_descent"
          Checks::FamilyWinAscentAndDescentCheck
        when :typographic_family_name
          Checks::TypographicFamilyNameCheck
        when :"varfont/consistent_axes"
          Checks::VarfontConsistentAxesCheck
        when :"opentype/STAT/ital_axis"
          Checks::OpentypeStatItalAxisCheck
        when :"opentype/family/bold_italic_unique_for_nameid1"
          Checks::OpentypeFamilyBoldItalicUniqueForNameid1Check
        when :"opentype/family/consistent_family_name"
          Checks::OpentypeFamilyConsistentFamilyNameCheck
        when :"opentype/family/equal_font_versions"
          Checks::OpentypeFamilyEqualFontVersionsCheck
        when :"opentype/family/max_4_fonts_per_family_name"
          Checks::OpentypeFamilyMax4FontsPerFamilyNameCheck
        when :"opentype/family/panose_familytype"
          Checks::OpentypeFamilyPanoseFamilytypeCheck
        when :"opentype/family/underline_thickness"
          Checks::OpentypeFamilyUnderlineThicknessCheck
        when :"opentype/family/unique_names"
          Checks::OpentypeFamilyUniqueNamesCheck
        when :"opentype/varfont/family_axis_ranges"
          Checks::OpentypeVarfontFamilyAxisRangesCheck
        when :"googlefonts/article/images"
          Checks::GooglefontsArticleImagesCheck
        when :"googlefonts/axes_match"
          Checks::GooglefontsAxesMatchCheck
        when :"googlefonts/description/broken_links"
          Checks::GooglefontsDescriptionBrokenLinksCheck
        when :"googlefonts/description/eof_linebreak"
          Checks::GooglefontsDescriptionEofLinebreakCheck
        when :"googlefonts/description/git_url"
          Checks::GooglefontsDescriptionGitUrlCheck
        when :"googlefonts/description/has_article"
          Checks::GooglefontsDescriptionHasArticleCheck
        when :"googlefonts/description/has_unsupported_elements"
          Checks::GooglefontsDescriptionHasUnsupportedElementsCheck
        when :"googlefonts/description/min_length"
          Checks::GooglefontsDescriptionMinLengthCheck
        when :"googlefonts/description/no_free_word"
          Checks::GooglefontsDescriptionNoFreeWordCheck
        when :"googlefonts/description/urls"
          Checks::GooglefontsDescriptionUrlsCheck
        when :"googlefonts/description/valid_html"
          Checks::GooglefontsDescriptionValidHtmlCheck
        when :"googlefonts/family/equal_codepoint_coverage"
          Checks::GooglefontsFamilyEqualCodepointCoverageCheck
        when :"googlefonts/family/file_size"
          Checks::GooglefontsFamilyFileSizeCheck
        when :"googlefonts/family/has_license"
          Checks::GooglefontsFamilyHasLicenseCheck
        when :"googlefonts/family/italics_have_roman_counterparts"
          Checks::GooglefontsFamilyItalicsHaveRomanCounterpartsCheck
        when :"googlefonts/family/tnum_horizontal_metrics"
          Checks::GooglefontsFamilyTnumHorizontalMetricsCheck
        when :"googlefonts/font_copyright"
          Checks::GooglefontsFontCopyrightCheck
        when :"googlefonts/glyph_coverage"
          Checks::GooglefontsGlyphCoverageCheck
        when :"googlefonts/license/OFL_body_text"
          Checks::GooglefontsLicenseOflBodyTextCheck
        when :"googlefonts/license/OFL_copyright"
          Checks::GooglefontsLicenseOflCopyrightCheck
        when :"googlefonts/metadata/axes"
          Checks::GooglefontsMetadataAxesCheck
        when :"googlefonts/metadata/broken_links"
          Checks::GooglefontsMetadataBrokenLinksCheck
        when :"googlefonts/metadata/can_render_samples"
          Checks::GooglefontsMetadataCanRenderSamplesCheck
        when :"googlefonts/metadata/category"
          Checks::GooglefontsMetadataCategoryCheck
        when :"googlefonts/metadata/consistent_repo_urls"
          Checks::GooglefontsMetadataConsistentRepoUrlsCheck
        when :"googlefonts/metadata/consistent_with_fonts"
          Checks::GooglefontsMetadataConsistentWithFontsCheck
        when :"googlefonts/metadata/copyright"
          Checks::GooglefontsMetadataCopyrightCheck
        when :"googlefonts/metadata/designer_profiles"
          Checks::GooglefontsMetadataDesignerProfilesCheck
        when :"googlefonts/metadata/escaped_strings"
          Checks::GooglefontsMetadataEscapedStringsCheck
        when :"googlefonts/metadata/family_directory_name"
          Checks::GooglefontsMetadataFamilyDirectoryNameCheck
        when :"googlefonts/metadata/familyname"
          Checks::GooglefontsMetadataFamilynameCheck
        when :"googlefonts/metadata/has_regular"
          Checks::GooglefontsMetadataHasRegularCheck
        when :"googlefonts/metadata/license"
          Checks::GooglefontsMetadataLicenseCheck
        when :"googlefonts/metadata/primary_script"
          Checks::GooglefontsMetadataPrimaryScriptCheck
        when :"googlefonts/metadata/regular_is_400"
          Checks::GooglefontsMetadataRegularIs400Check
        when :"googlefonts/metadata/reserved_font_name"
          Checks::GooglefontsMetadataReservedFontNameCheck
        when :"googlefonts/metadata/subsets_correct"
          Checks::GooglefontsMetadataSubsetsCorrectCheck
        when :"googlefonts/metadata/unreachable_subsetting"
          Checks::GooglefontsMetadataUnreachableSubsettingCheck
        when :"googlefonts/metadata/valid_primary_script_language"
          Checks::GooglefontsMetadataValidPrimaryScriptLanguageCheck
        when :"googlefonts/metadata/validate"
          Checks::GooglefontsMetadataValidateCheck
        when :"googlefonts/metadata/weightclass"
          Checks::GooglefontsMetadataWeightclassCheck
        when :"googlefonts/repo/ascii_filenames"
          Checks::GooglefontsRepoAsciiFilenamesCheck
        when :"googlefonts/repo/vf_has_static_fonts"
          Checks::GooglefontsRepoVfHasStaticFontsCheck
        when :"googlefonts/tofu"
          Checks::GooglefontsTofuCheck
        when :outline_alignment_miss
          Checks::OutlineAlignmentMissCheck
        when :outline_colinear_vectors
          Checks::OutlineColinearVectorsCheck
        when :outline_direction
          Checks::OutlineDirectionCheck
        when :outline_jaggy_segments
          Checks::OutlineJaggySegmentsCheck
        when :outline_semi_vertical
          Checks::OutlineSemiVerticalCheck
        when :outline_short_segments
          Checks::OutlineShortSegmentsCheck
        when :overlapping_path_segments
          Checks::OverlappingPathSegmentsCheck
        when :missing_small_caps_glyphs
          Checks::MissingSmallCapsGlyphsCheck
        when :overlaps_bit
          Checks::OverlapsBitCheck
        when :unreachable_glyphs
          Checks::UnreachableGlyphsCheck
        when :arabic_high_hamza
          Checks::ArabicHighHamzaCheck
        when :case_mapping
          Checks::CaseMappingCheck
        when :dotted_circle
          Checks::DottedCircleCheck
        when :"opentype/fsselection"
          Checks::OpentypeFsselectionCheck
        when :"opentype/italic_angle"
          Checks::OpentypeItalicAngleCheck
        when :"opentype/mac_style"
          Checks::OpentypeMacStyleCheck
        when :"opentype/slant_direction"
          Checks::OpentypeSlantDirectionCheck
        when :"adobefonts/STAT_strings"
          Checks::AdobefontsStatStringsCheck
        when :"googlefonts/STAT/axisregistry"
          Checks::GooglefontsStatAxisregistryCheck
        when :"googlefonts/STAT/compulsory_axis_values"
          Checks::GooglefontsStatCompulsoryAxisValuesCheck
        when :"googlefonts/metadata/valid_nameid25"
          Checks::GooglefontsMetadataValidNameid25Check
        when :"googlefonts/fvar_instances"
          Checks::GooglefontsFvarInstancesCheck
        when :"googlefonts/weightclass"
          Checks::GooglefontsWeightclassCheck
        when :suspicious_sidebearings
          Checks::SuspiciousSidebearingsCheck
        when :tabular_kerning
          Checks::TabularKerningCheck
        when :hinting_impact
          Checks::HintingImpactCheck
        when :freetype_rasterizer
          Checks::FreetypeRasterizerCheck
        when :interpolation_issues
          Checks::InterpolationIssuesCheck
        when :"varfont/duplexed_axis_reflow"
          Checks::VarfontDuplexedAxisReflowCheck
        when :"googlefonts/cjk_vertical_metrics"
          Checks::GooglefontsCjkVerticalMetricsCheck
        when :"googlefonts/cjk_vertical_metrics_regressions"
          Checks::GooglefontsCjkVerticalMetricsRegressionsCheck
        when :"googlefonts/vertical_metrics_regressions"
          Checks::GooglefontsVerticalMetricsRegressionsCheck
        when :soft_dotted
          Checks::SoftDottedCheck
        when :"googlefonts/render_own_name"
          Checks::GooglefontsRenderOwnNameCheck
        when :"googlefonts/font_names"
          Checks::GooglefontsFontNamesCheck
        when :"googlefonts/axisregistry/fvar_axis_defaults"
          Checks::GooglefontsAxisregistryFvarAxisDefaultsCheck
        when :"googlefonts/axisregistry/fvar_axis_ranges"
          Checks::GooglefontsAxisregistryFvarAxisRangesCheck
        when :"shaping/forbidden"
          Checks::ShapingForbiddenCheck
        when :"shaping/regression"
          Checks::ShapingRegressionCheck
        when :"googlefonts/glyphsets/shape_languages"
          Checks::GooglefontsGlyphsetsShapeLanguagesCheck
        when :"googlefonts/version_bump"
          Checks::GooglefontsVersionBumpCheck
        when :"googlefonts/repo/dirname_matches_nameid_1"
          Checks::GooglefontsRepoDirnameMatchesNameid1Check
        when :"googlefonts/canonical_filename"
          Checks::GooglefontsCanonicalFilenameCheck
        end
      end
    end
  end
end
