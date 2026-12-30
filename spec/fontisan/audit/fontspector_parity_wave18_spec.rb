# frozen_string_literal: true

require "spec_helper"

RSpec.describe "fontspector parity wave 18" do
  it "registers every wave-18 check in the fontspector profile" do
    checks = Fontisan::Audit::CheckRegistry.for(:fontspector)
    classes = [
      Fontisan::Audit::Checks::FamilyUniquenessFirst31CharactersCheck,
      Fontisan::Audit::Checks::FamilyVerticalMetricsCheck,
      Fontisan::Audit::Checks::FamilyWinAscentAndDescentCheck,
      Fontisan::Audit::Checks::TypographicFamilyNameCheck,
      Fontisan::Audit::Checks::VarfontConsistentAxesCheck,
      Fontisan::Audit::Checks::OpentypeStatItalAxisCheck,
      Fontisan::Audit::Checks::OpentypeFamilyBoldItalicUniqueForNameid1Check,
      Fontisan::Audit::Checks::OpentypeFamilyConsistentFamilyNameCheck,
      Fontisan::Audit::Checks::OpentypeFamilyEqualFontVersionsCheck,
      Fontisan::Audit::Checks::OpentypeFamilyMax4FontsPerFamilyNameCheck,
      Fontisan::Audit::Checks::OpentypeFamilyPanoseFamilytypeCheck,
      Fontisan::Audit::Checks::OpentypeFamilyUnderlineThicknessCheck,
      Fontisan::Audit::Checks::OpentypeFamilyUniqueNamesCheck,
      Fontisan::Audit::Checks::OpentypeVarfontFamilyAxisRangesCheck,
      Fontisan::Audit::Checks::GooglefontsArticleImagesCheck,
      Fontisan::Audit::Checks::GooglefontsAxesMatchCheck,
      Fontisan::Audit::Checks::GooglefontsDescriptionBrokenLinksCheck,
      Fontisan::Audit::Checks::GooglefontsDescriptionEofLinebreakCheck,
      Fontisan::Audit::Checks::GooglefontsDescriptionGitUrlCheck,
      Fontisan::Audit::Checks::GooglefontsDescriptionHasArticleCheck,
      Fontisan::Audit::Checks::GooglefontsDescriptionHasUnsupportedElementsCheck,
      Fontisan::Audit::Checks::GooglefontsDescriptionMinLengthCheck,
      Fontisan::Audit::Checks::GooglefontsDescriptionNoFreeWordCheck,
      Fontisan::Audit::Checks::GooglefontsDescriptionUrlsCheck,
      Fontisan::Audit::Checks::GooglefontsDescriptionValidHtmlCheck,
      Fontisan::Audit::Checks::GooglefontsFamilyEqualCodepointCoverageCheck,
      Fontisan::Audit::Checks::GooglefontsFamilyFileSizeCheck,
      Fontisan::Audit::Checks::GooglefontsFamilyHasLicenseCheck,
      Fontisan::Audit::Checks::GooglefontsFamilyItalicsHaveRomanCounterpartsCheck,
      Fontisan::Audit::Checks::GooglefontsFamilyTnumHorizontalMetricsCheck,
      Fontisan::Audit::Checks::GooglefontsFontCopyrightCheck,
      Fontisan::Audit::Checks::GooglefontsGlyphCoverageCheck,
      Fontisan::Audit::Checks::GooglefontsLicenseOflBodyTextCheck,
      Fontisan::Audit::Checks::GooglefontsLicenseOflCopyrightCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataAxesCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataBrokenLinksCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataCanRenderSamplesCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataCategoryCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataConsistentRepoUrlsCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataConsistentWithFontsCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataCopyrightCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataDesignerProfilesCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataEscapedStringsCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataFamilyDirectoryNameCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataFamilynameCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataHasRegularCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataLicenseCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataPrimaryScriptCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataRegularIs400Check,
      Fontisan::Audit::Checks::GooglefontsMetadataReservedFontNameCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataSubsetsCorrectCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataUnreachableSubsettingCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataValidPrimaryScriptLanguageCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataValidateCheck,
      Fontisan::Audit::Checks::GooglefontsMetadataWeightclassCheck,
      Fontisan::Audit::Checks::GooglefontsRepoAsciiFilenamesCheck,
      Fontisan::Audit::Checks::GooglefontsRepoVfHasStaticFontsCheck,
      Fontisan::Audit::Checks::GooglefontsTofuCheck,
    ]
    classes.each { |klass| expect(checks).to include(klass) }
  end

  describe Fontisan::Audit::Checks::FamilyUniquenessFirst31CharactersCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"family/uniqueness_first_31_characters")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::FamilyVerticalMetricsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"family/vertical_metrics")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::FamilyWinAscentAndDescentCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"family/win_ascent_and_descent")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::TypographicFamilyNameCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:typographic_family_name)
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::VarfontConsistentAxesCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"varfont/consistent_axes")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeStatItalAxisCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"opentype/STAT/ital_axis")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeFamilyBoldItalicUniqueForNameid1Check do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"opentype/family/bold_italic_unique_for_nameid1")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeFamilyConsistentFamilyNameCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"opentype/family/consistent_family_name")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeFamilyEqualFontVersionsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"opentype/family/equal_font_versions")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeFamilyMax4FontsPerFamilyNameCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"opentype/family/max_4_fonts_per_family_name")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeFamilyPanoseFamilytypeCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"opentype/family/panose_familytype")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeFamilyUnderlineThicknessCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"opentype/family/underline_thickness")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeFamilyUniqueNamesCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"opentype/family/unique_names")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeVarfontFamilyAxisRangesCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"opentype/varfont/family_axis_ranges")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsArticleImagesCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/article/images")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsAxesMatchCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/axes_match")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsDescriptionBrokenLinksCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/description/broken_links")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsDescriptionEofLinebreakCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/description/eof_linebreak")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsDescriptionGitUrlCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/description/git_url")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsDescriptionHasArticleCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/description/has_article")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsDescriptionHasUnsupportedElementsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/description/has_unsupported_elements")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsDescriptionMinLengthCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/description/min_length")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsDescriptionNoFreeWordCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/description/no_free_word")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsDescriptionUrlsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/description/urls")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsDescriptionValidHtmlCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/description/valid_html")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsFamilyEqualCodepointCoverageCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/family/equal_codepoint_coverage")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsFamilyFileSizeCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/family/file_size")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsFamilyHasLicenseCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/family/has_license")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsFamilyItalicsHaveRomanCounterpartsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/family/italics_have_roman_counterparts")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsFamilyTnumHorizontalMetricsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/family/tnum_horizontal_metrics")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsFontCopyrightCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/font_copyright")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsGlyphCoverageCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/glyph_coverage")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsLicenseOflBodyTextCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/license/OFL_body_text")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsLicenseOflCopyrightCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/license/OFL_copyright")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataAxesCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/axes")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataBrokenLinksCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/broken_links")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataCanRenderSamplesCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/can_render_samples")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataCategoryCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/category")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataConsistentRepoUrlsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/consistent_repo_urls")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataConsistentWithFontsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/consistent_with_fonts")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataCopyrightCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/copyright")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataDesignerProfilesCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/designer_profiles")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataEscapedStringsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/escaped_strings")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataFamilyDirectoryNameCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/family_directory_name")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataFamilynameCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/familyname")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataHasRegularCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/has_regular")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataLicenseCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/license")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataPrimaryScriptCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/primary_script")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataRegularIs400Check do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/regular_is_400")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataReservedFontNameCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/reserved_font_name")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataSubsetsCorrectCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/subsets_correct")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataUnreachableSubsettingCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/unreachable_subsetting")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataValidPrimaryScriptLanguageCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/valid_primary_script_language")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataValidateCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/validate")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataWeightclassCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/metadata/weightclass")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsRepoAsciiFilenamesCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/repo/ascii_filenames")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsRepoVfHasStaticFontsCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/repo/vf_has_static_fonts")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsTofuCheck do
    it ".code returns the verbatim Fontspector id" do
      expect(described_class.code).to eq(:"googlefonts/tofu")
    end

    it "skips the per-font audit without issues" do
      font = Struct.new(:source_path).new(nil)
      expect(described_class.call(font)).to eq([])
    end
  end
end
