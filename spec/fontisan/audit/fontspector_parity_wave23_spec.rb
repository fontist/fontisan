# frozen_string_literal: true

require "spec_helper"

Wave23Record = Struct.new(:platform_id, :encoding_id, :language_id,
                          :name_id, :string)
Wave23NameTable = Struct.new(:name_records) do
  def decode_all_strings; end
end
Wave23Os2 = Struct.new(:us_weight_class)
Wave23Fvar = Struct.new(:axes, :instances)
Wave23FakeFont = Struct.new(:tables) do
  def has_table?(tag)
    tables.key?(tag)
  end

  def table(tag)
    tables[tag]
  end

  def table_data(tag)
    tables["data.#{tag}"]
  end
end

WAVE23_CHECKS = {
  Fontisan::Audit::Checks::GooglefontsFontNamesCheck =>
    :"googlefonts/font_names",
  Fontisan::Audit::Checks::GooglefontsAxisregistryFvarAxisDefaultsCheck =>
    :"googlefonts/axisregistry/fvar_axis_defaults",
  Fontisan::Audit::Checks::GooglefontsAxisregistryFvarAxisRangesCheck =>
    :"googlefonts/axisregistry/fvar_axis_ranges",
  Fontisan::Audit::Checks::ShapingForbiddenCheck => :"shaping/forbidden",
  Fontisan::Audit::Checks::ShapingRegressionCheck => :"shaping/regression",
  Fontisan::Audit::Checks::GooglefontsGlyphsetsShapeLanguagesCheck =>
    :"googlefonts/glyphsets/shape_languages",
  Fontisan::Audit::Checks::GooglefontsVersionBumpCheck =>
    :"googlefonts/version_bump",
  Fontisan::Audit::Checks::GooglefontsRepoDirnameMatchesNameid1Check =>
    :"googlefonts/repo/dirname_matches_nameid_1",
  Fontisan::Audit::Checks::GooglefontsCanonicalFilenameCheck =>
    :"googlefonts/canonical_filename",
}.freeze

WAVE23_SKIPPED_CHECKS = [
  Fontisan::Audit::Checks::ShapingForbiddenCheck,
  Fontisan::Audit::Checks::ShapingRegressionCheck,
  Fontisan::Audit::Checks::GooglefontsGlyphsetsShapeLanguagesCheck,
  Fontisan::Audit::Checks::GooglefontsVersionBumpCheck,
  Fontisan::Audit::Checks::GooglefontsRepoDirnameMatchesNameid1Check,
  Fontisan::Audit::Checks::GooglefontsCanonicalFilenameCheck,
].freeze

RSpec.describe "Audit Fontspector parity checks (wave 23)" do
  let(:ttf) { Fontisan::FontLoader.load("spec/fixtures/fonttools/TestTTF.ttf") }
  let(:otf) { Fontisan::FontLoader.load("spec/fixtures/fonttools/TestOTF.otf") }

  def name_records(family: "Cabin", subfamily: "Regular",
                   full: "#{family} #{subfamily}",
                   postscript: "#{family}-#{subfamily}".delete(" "))
    [
      [3, 1, 0x0409, 1, family],
      [3, 1, 0x0409, 2, subfamily],
      [3, 1, 0x0409, 4, full],
      [3, 1, 0x0409, 6, postscript],
    ].map { |values| Wave23Record.new(*values) }
  end

  def fake_font(records: name_records, weight_class: 400, axes: nil,
                instances: [])
    tables = {
      "name" => Wave23NameTable.new(records),
      "OS/2" => Wave23Os2.new(weight_class),
    }
    if axes
      axis_struct = Struct.new(:axis_tag, :min_value, :max_value,
                               :default_value)
      tables["fvar"] = Wave23Fvar.new(
        axes.map do |tag, min, default, max|
          axis_struct.new(tag, min, max, default)
        end,
        instances,
      )
    end
    Wave23FakeFont.new(tables)
  end

  WAVE23_CHECKS.each do |klass, code|
    describe klass do
      it "has code #{code.inspect}" do
        expect(klass.code).to eq(code)
      end
    end
  end

  it "registers the wave 23 checks in the fontspector profile" do
    codes = WAVE23_CHECKS.values
    codes.each do |code|
      expect(Fontisan::Audit::CheckRegistry.check_for(code)).not_to be_nil
    end
    index_of = Fontisan::Validation::Runner
      .requirements_for("fontspector").map { |req| req.id.to_s }
    positions = codes.map { |code| index_of.index(code.to_s) }
    expect(positions).to all(be_a(Integer))
    expect(positions).to eq(positions.sort)
    profile = Fontisan::Audit::CheckRegistry.for(:fontspector)
    codes.each do |code|
      expect(profile).to include(Fontisan::Audit::CheckRegistry.check_for(code))
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsAxisregistryFvarAxisDefaultsCheck do
    it "returns no issues for static fonts" do
      expect(described_class.call(ttf)).to be_empty
    end

    it "passes axes whose defaults are registered fallbacks" do
      font = fake_font(axes: [["wght", 100.0, 400.0, 900.0],
                              ["opsz", 6.0, 14.0, 144.0]])
      expect(described_class.call(font)).to be_empty
    end

    it "flags an unregistered axis default" do
      font = fake_font(axes: [["wght", 100.0, 450.0, 900.0]])
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.category)
        .to eq("googlefonts/axisregistry/fvar_axis_defaults")
      expect(issues.first.severity).to eq("error")
      expect(issues.first.location).to eq("fvar.axes.wght")
      expect(issues.first.message).to eq(
        "The defaul value wght:450 is not registered as an axis fallback " \
        "name on the Google Axis Registry.\n\tYou should consider " \
        "suggesting the addition of this value to the registry or adopted " \
        "one of the existing fallback names for this axis:\n\t" \
        "100, 200, 300, 400, 500, 600, 700, 800, 900",
      )
    end

    it "formats fractional defaults and fallbacks" do
      font = fake_font(axes: [["wdth", 25.0, 63.5, 300.0]])
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include("wdth:63.5")
      expect(issues.first.message).to end_with(
        "25, 50, 62.5, 75, 87.5, 100, 112.5, 125, 150, 200",
      )
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsAxisregistryFvarAxisRangesCheck do
    it "returns no issues for static fonts" do
      expect(described_class.call(ttf)).to be_empty
    end

    it "passes axes within the registry bounds" do
      font = fake_font(axes: [["wght", 100.0, 400.0, 900.0],
                              ["wdth", 25.0, 100.0, 300.0]])
      expect(described_class.call(font)).to be_empty
    end

    it "flags minimum and maximum out of range in order" do
      font = fake_font(axes: [["wght", 0.0, 400.0, 1100.0]])
      issues = described_class.call(font)
      expect(issues.map(&:location)).to eq(%w[fvar.axes.wght fvar.axes.wght])
      expect(issues.map(&:severity)).to eq(%w[error error])
      expect(issues[0].message).to eq(
        "The 'wght' (Weight) axis minimum value 0 is below the Google Fonts " \
        "Axis Registry minimum of 1.",
      )
      expect(issues[1].message).to eq(
        "The 'wght' (Weight) axis maximum value 1100 exceeds the Google " \
        "Fonts Axis Registry maximum of 1000.",
      )
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsFontNamesCheck do
    it "warns about the missing Regular and reports bad names on TestTTF" do
      issues = described_class.call(ttf)
      expect(issues.size).to eq(2)
      expect(issues[0].severity).to eq("warning")
      expect(issues[0].location).to eq("name.nameID.4")
      expect(issues[0].message).to eq("Regular missing from full name")
      expect(issues[1].severity).to eq("error")
      expect(issues[1].location).to eq("name")
      expect(issues[1].message).to include("Font names are incorrect:")
      expect(issues[1].message)
        .to include("| Full Name                  | **Test TTF**    | **Test TTF Regular** |")
    end

    it "passes a font whose names match the Google Fonts scheme" do
      font = fake_font(
        records: name_records(family: "Cabin", subfamily: "Bold"),
        weight_class: 700,
      )
      expect(described_class.call(font)).to be_empty
    end

    it "passes a variable font whose names match" do
      font = fake_font(
        records: name_records(family: "Cabin", subfamily: "Regular"),
        axes: [["wght", 100.0, 400.0, 900.0]],
      )
      expect(described_class.call(font)).to be_empty
    end

    it "flags Regular Italic" do
      font = fake_font(
        records: name_records(family: "Cabin", subfamily: "Regular Italic",
                              full: "Cabin Regular Italic",
                              postscript: "Cabin-RegularItalic"),
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.location).to eq("name.nameID.2")
      expect(issues.first.message)
        .to eq("Subfamily name should be 'Italic' not 'Regular Italic'")
    end

    it "suggests the style name for the usWeightClass" do
      font = fake_font(
        records: name_records(family: "Cabin", subfamily: "XBold",
                              full: "Cabin XBold",
                              postscript: "Cabin-XBold"),
        weight_class: 800,
      )
      issues = described_class.call(font)
      expect(issues.first.message).to eq(
        "Unsupported style name 'XBold' for static font. OS/2 " \
        "usWeightClass is 800, so suggested style name is 'ExtraBold'.",
      )
    end

    it "suggests a style name for a typo" do
      font = fake_font(
        records: name_records(family: "Cabin", subfamily: "Boldd",
                              full: "Cabin Boldd", postscript: "Cabin-Boldd"),
      )
      issues = described_class.call(font)
      expect(issues.first.message).to eq(
        "Unsupported style name 'Boldd' for static font. Did you mean 'Bold'?",
      )
    end

    it "lists the supported static styles for an unsupported name" do
      font = fake_font(
        records: name_records(family: "Cabin", subfamily: "GenericName",
                              full: "Cabin GenericName",
                              postscript: "Cabin-GenericName"),
      )
      issues = described_class.call(font)
      expect(issues.first.message).to eq(
        "Unsupported style name GenericName for static font. Expected one " \
        "of #{Fontisan::Audit::ExpectedFontNames::STATIC_STYLE_NAMES.inspect}, " \
        "got 'GenericName'.",
      )
    end

    it "warns and stops for a Morph axis" do
      font = fake_font(
        records: name_records,
        axes: [["MORF", 0.0, 0.0, 1.0]],
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
      expect(issues.first.location).to eq("fvar.axes.MORF")
      expect(issues.first.message).to start_with("Font has a Morph axis.")
    end
  end

  describe "context-dependent checks skipped by the per-font audit" do
    WAVE23_SKIPPED_CHECKS.each do |klass|
      it "#{klass} returns no issues" do
        expect(klass.call(ttf)).to eq([])
        expect(klass.call(otf)).to eq([])
        expect(klass.call(fake_font)).to eq([])
      end
    end
  end
end
