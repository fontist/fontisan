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
        end
      end
    end
  end
end
