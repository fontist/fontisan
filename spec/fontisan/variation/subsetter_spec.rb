# frozen_string_literal: true

require "spec_helper"
require "fontisan/ufo/compile"
require_relative "../../support/cff2_charstring_evaluator"

RSpec.describe Fontisan::Variation::Subsetter do
  let(:ttf_path) do
    File.expand_path("../../fixtures/fonts/MonaSansVF/" \
                     "MonaSansVF[wght,opsz].ttf", __dir__)
  end
  let(:static_path) do
    File.expand_path("../../fixtures/fonts/Rupali/Rupali_0.72.ttf", __dir__)
  end

  let(:ttf_font) { Fontisan::FontLoader.load(ttf_path) }
  let(:sample_text) { "Helo" }

  let(:cff2_font) { build_cff2_variable_font }

  # Build a real variable CFF2 OpenType font from in-memory UFO masters.
  def build_cff2_variable_font
    axes = [
      { tag: "wght", min: 100, default: 400, max: 900, name_id: 256 },
      { tag: "wdth", min: 100, default: 100, max: 200, name_id: 257 },
    ]
    default = ufo_font(100, 100)
    masters = [
      { font: ufo_font(120, 100), location: { "wght" => 1.0 } },
      { font: ufo_font(100, 140), location: { "wdth" => 1.0 } },
    ]
    tables = Fontisan::Ufo::Compile::VariableOtf.new(
      default, master_fonts: masters, axes: axes
    ).build_tables
    raw = tables.transform_values do |value|
      value.respond_to?(:to_binary_s) ? value.to_binary_s.b : value.b
    end
    Fontisan::OpenTypeFont.from_tables(raw)
  end

  def ufo_font(x, y)
    font = Fontisan::Ufo::Font.new
    font.info.family_name = "Test"
    font.info.style_name = "Regular"
    font.info.version_major = 1
    font.info.version_minor = 0
    font.info.units_per_em = 1000
    notdef = Fontisan::Ufo::Glyph.new(name: ".notdef")
    notdef.width = 500
    font.glyphs[".notdef"] = notdef
    %w[A B C].each_with_index do |name, index|
      glyph = Fontisan::Ufo::Glyph.new(name: name)
      glyph.width = 500
      glyph.add_unicode(0x41 + index)
      glyph.add_contour(Fontisan::Ufo::Contour.new([
                                                     Fontisan::Ufo::Point.new(x: 0, y: 0, type: "line"),
                                                     Fontisan::Ufo::Point.new(x: x, y: 0, type: "line"),
                                                     Fontisan::Ufo::Point.new(x: x, y: y, type: "line"),
                                                   ]))
      font.glyphs[name] = glyph
    end
    font
  end

  # Extract a glyph's outline bytes from a static glyf/loca table pair.
  def glyph_bytes(tables, gid)
    head = tables["head"]
    long = head.byteslice(50, 2).unpack1("s>") == 1
    loca = if long
             tables["loca"].unpack("N*")
           else
             tables["loca"].unpack("n*").map { |value| value * 2 }
           end
    tables["glyf"].byteslice(loca[gid]...loca[gid + 1]).to_s
  end

  # Horizontal advance for +gid+ from raw hhea/hmtx tables.
  def advance_for(tables, gid)
    num_hmetrics = tables["hhea"].byteslice(34, 2).unpack1("n")
    index = [gid, num_hmetrics - 1].min
    tables["hmtx"].byteslice(index * 4 + 2, 2).unpack1("n")
  end

  # Character map from a font or raw table set.
  def cmap_for(font)
    font.table("cmap").unicode_mappings
  end

  def cff2_charstrings(raw)
    reader = Fontisan::Tables::Cff2::TableReader.new(raw)
    top_dict = reader.read_top_dict
    Fontisan::Tables::Cff2::Index.read(raw, top_dict[17]).to_a
  end

  def axis_defaults(font)
    font.table("fvar").axes.to_h do |axis|
      [axis.axis_tag, axis.default_value]
    end
  end

  def sample_gids(font)
    cmap = cmap_for(font)
    gids = sample_text.each_char.map { |ch| cmap.fetch(ch.ord) }.uniq.sort
    gids.unshift(0)
  end

  describe "#initialize" do
    it "initializes with font and default options" do
      subsetter = described_class.new(ttf_font)

      expect(subsetter.font).to equal(ttf_font)
      expect(subsetter.options[:validate]).to be true
      expect(subsetter.options[:optimize]).to be true
      expect(subsetter.options[:region_threshold]).to eq(0.01)
      expect(subsetter.validator).to be_a(Fontisan::Variation::Validator)
    end

    it "accepts custom options" do
      subsetter = described_class.new(
        ttf_font, validate: false, optimize: false, region_threshold: 0.001
      )

      expect(subsetter.options[:validate]).to be false
      expect(subsetter.options[:optimize]).to be false
      expect(subsetter.options[:region_threshold]).to eq(0.001)
    end
  end

  describe "#subset_glyphs" do
    it "filters TrueType variation data and keeps outlines and metrics in sync" do
      source_cmap = cmap_for(ttf_font)
      gids = sample_gids(ttf_font)

      subsetter = described_class.new(ttf_font)
      result = subsetter.subset_glyphs(gids)
      tables = result[:tables]

      expect(result[:report][:operation]).to eq(:subset_glyphs)
      expect(result[:report][:original_glyph_count]).to eq(759)
      expect(result[:report][:subset_glyph_count]).to be < 759
      expect(result[:report][:gvar_updated]).to be true
      expect(result[:report][:fvar_updated]).to be true
      expect(result[:report][:validation][:valid]).to be true
      expect(tables.keys).to include("fvar", "avar", "STAT", "gvar")

      subset_font = Fontisan::TrueTypeFont.from_tables(tables)
      subset_cmap = cmap_for(subset_font)
      source_raw = ttf_font.table_data
      defaults = axis_defaults(ttf_font)
      locations = [
        { "wght" => 200, "opsz" => defaults["opsz"], "ital" => defaults["ital"] },
        { "wght" => 550, "opsz" => 50, "ital" => defaults["ital"] },
        { "wght" => 900, "opsz" => defaults["opsz"], "ital" => defaults["ital"] },
      ]
      locations.each do |coords|
        source_static = Fontisan::Variation::Instancing::TrueTypeInstancer
          .new(source_raw, coords).call
        subset_static = Fontisan::Variation::Instancing::TrueTypeInstancer
          .new(tables, coords).call
        sample_text.each_char do |ch|
          old_gid = source_cmap.fetch(ch.ord)
          new_gid = subset_cmap.fetch(ch.ord)
          expect(glyph_bytes(subset_static, new_gid))
            .to eq(glyph_bytes(source_static, old_gid))
          expect(advance_for(subset_static, new_gid))
            .to eq(advance_for(source_static, old_gid))
        end
      end
    end

    it "filters CFF2 charstrings and FDSelect with remapped glyph IDs" do
      source_cmap = cmap_for(cff2_font)
      gids = [0, source_cmap.fetch(0x41), source_cmap.fetch(0x42)]

      subsetter = described_class.new(cff2_font)
      result = subsetter.subset_glyphs(gids)
      tables = result[:tables]

      expect(result[:report][:cff2_updated]).to be true
      expect(result[:report][:validation][:valid]).to be true
      expect(tables.keys).to include("CFF2", "fvar", "STAT", "avar")

      source_cs = cff2_charstrings(cff2_font.table_data("CFF2"))
      subset_cs = cff2_charstrings(tables["CFF2"])
      subset_font = Fontisan::OpenTypeFont.from_tables(tables)
      subset_cmap = cmap_for(subset_font)
      expect(subset_cs.length)
        .to eq(Fontisan::Tables::Maxp.read(tables["maxp"]).num_glyphs)
      ["A", "B"].each do |ch|
        expect(subset_cs[subset_cmap.fetch(ch.ord)])
          .to eq(source_cs[source_cmap.fetch(ch.ord)])
      end
    end

    it "raises for an invalid input variable font when validation is enabled" do
      static_font = Fontisan::FontLoader.load(static_path)
      subsetter = described_class.new(static_font)

      expect { subsetter.subset_glyphs([0, 1]) }
        .to raise_error(Fontisan::InvalidVariationDataError, /Invalid input font/)
    end
  end

  describe "#subset_axes" do
    it "prunes dropped axes from fvar, avar, STAT and gvar" do
      subsetter = described_class.new(ttf_font)
      result = subsetter.subset_axes(["wght"])
      tables = result[:tables]

      expect(result[:report][:operation]).to eq(:subset_axes)
      expect(result[:report][:original_axis_count]).to eq(3)
      expect(result[:report][:subset_axis_count]).to eq(1)
      expect(result[:report][:axes_removed]).to eq(2)
      expect(result[:report][:removed_axes]).to eq(["opsz", "ital"])
      expect(result[:report][:validation][:valid]).to be true

      fvar = Fontisan::Variation::Subsetting::FvarTable.new(tables["fvar"])
      expect(fvar.axis_tags).to eq(["wght"])
      expect(Fontisan::Variation::Subsetting::GvarTable.new(tables["gvar"]).axis_count).to eq(1)
      stat_axes = Fontisan::Variation::Subsetting::StatTable.new(tables["STAT"])
        .axis_tags
      expect(stat_axes).to include("wght")
      expect(stat_axes).not_to include("opsz")

      defaults = axis_defaults(ttf_font)
      source_raw = ttf_font.table_data
      source_cmap = cmap_for(ttf_font)
      [200, 500, 900].each do |weight|
        source_static = Fontisan::Variation::Instancing::TrueTypeInstancer.new(
          source_raw,
          { "wght" => weight, "opsz" => defaults["opsz"],
            "ital" => defaults["ital"] },
        ).call
        subset_static = Fontisan::Variation::Instancing::TrueTypeInstancer.new(
          tables, { "wght" => weight }
        ).call
        sample_text.each_char do |ch|
          gid = source_cmap.fetch(ch.ord)
          expect(glyph_bytes(subset_static, gid))
            .to eq(glyph_bytes(source_static, gid))
          expect(advance_for(subset_static, gid))
            .to eq(advance_for(source_static, gid))
        end
      end
    end

    it "prunes CFF2 variation regions and rewrites blends for the kept axis" do
      subsetter = described_class.new(cff2_font)
      result = subsetter.subset_axes(["wght"])
      tables = result[:tables]

      expect(result[:report][:removed_axes]).to eq(["wdth"])
      expect(result[:report][:validation][:valid]).to be true
      fvar = Fontisan::Variation::Subsetting::FvarTable.new(tables["fvar"])
      expect(fvar.axis_tags).to eq(["wght"])

      regions = Fontisan::SpecHelpers::Cff2CharStringEvaluator
        .read_regions(tables["CFF2"])
      expect(regions[:axis_count]).to eq(1)
      expect(regions[:regions].length).to eq(1)
    end

    it "returns an error report when the font has no fvar table" do
      static_font = Fontisan::FontLoader.load(static_path)
      subsetter = described_class.new(static_font, validate: false)

      result = subsetter.subset_axes(["wght"])

      expect(result[:report][:error]).to eq("No fvar table")
    end

    it "raises when none of the requested axes exist" do
      subsetter = described_class.new(ttf_font, validate: false)

      expect { subsetter.subset_axes(["xxxx"]) }
        .to raise_error(ArgumentError, /None of the requested axes/)
    end
  end

  describe "#simplify_regions" do
    it "merges similar CFF2 variation regions and validates the result" do
      subsetter = described_class.new(cff2_font, region_threshold: 10.0)

      result = subsetter.simplify_regions
      report = result[:report]

      expect(report[:operation]).to eq(:simplify_regions)
      expect(report[:threshold]).to eq(10.0)
      expect(report[:regions_deduplicated]).to be_positive
      expect(report[:cff2_updated]).to be true
      expect(report[:validation][:valid]).to be true
      regions = Fontisan::SpecHelpers::Cff2CharStringEvaluator
        .read_regions(result[:tables]["CFF2"])
      expect(regions[:regions].length).to eq(1)
    end

    it "accepts a custom threshold" do
      subsetter = described_class.new(cff2_font, validate: false)

      result = subsetter.simplify_regions(threshold: 0.005)

      expect(result[:report][:threshold]).to eq(0.005)
    end
  end

  describe "#subset combined" do
    it "subsets glyphs, prunes axes, simplifies and matches source outlines" do
      source_cmap = cmap_for(ttf_font)
      gids = sample_gids(ttf_font)

      subsetter = described_class.new(ttf_font)
      result = subsetter.subset(glyphs: gids, axes: ["wght"], simplify: true)
      report = result[:report]
      tables = result[:tables]

      expect(report[:operation]).to eq(:combined_subset)
      expect(report[:steps].map { |step| step[:step] })
        .to eq(%i[subset_glyphs subset_axes simplify_regions])
      expect(report[:validation][:valid]).to be true

      subset_font = Fontisan::TrueTypeFont.from_tables(tables)
      subset_cmap = cmap_for(subset_font)
      defaults = axis_defaults(ttf_font)
      source_raw = ttf_font.table_data
      [200, 500, 900].each do |weight|
        source_static = Fontisan::Variation::Instancing::TrueTypeInstancer.new(
          source_raw,
          { "wght" => weight, "opsz" => defaults["opsz"],
            "ital" => defaults["ital"] },
        ).call
        subset_static = Fontisan::Variation::Instancing::TrueTypeInstancer.new(
          tables, { "wght" => weight }
        ).call
        sample_text.each_char do |ch|
          source_gid = source_cmap.fetch(ch.ord)
          subset_gid = subset_cmap.fetch(ch.ord)
          expect(glyph_bytes(subset_static, subset_gid))
            .to eq(glyph_bytes(source_static, source_gid))
          expect(advance_for(subset_static, subset_gid))
            .to eq(advance_for(source_static, source_gid))
        end
      end
    end

    it "supports combined glyph and axis subsetting for CFF2 fonts" do
      source_cmap = cmap_for(cff2_font)
      gids = [0, source_cmap.fetch(0x41)]

      subsetter = described_class.new(cff2_font)
      result = subsetter.subset(glyphs: gids, axes: ["wght"], simplify: true)
      report = result[:report]

      expect(report[:operation]).to eq(:combined_subset)
      expect(report[:steps].map { |step| step[:step] })
        .to eq(%i[subset_glyphs subset_axes simplify_regions])
      expect(report[:validation][:valid]).to be true
      expect(result[:tables].keys).to include("CFF2")
    end
  end
end
