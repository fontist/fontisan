# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Variation::Subsetter do
  let(:noto_path) do
    File.expand_path("../../../corpus/fonts/noto-sans-vf-wdth-wght/" \
                     "NotoSans[wdth,wght].ttf", __dir__)
  end
  let(:cff2_path) do
    File.expand_path("../../../corpus/fonts/source-sans-3-vf-upright-cff2/" \
                     "SourceSans3VF-Upright.otf", __dir__)
  end
  let(:static_path) do
    File.expand_path("../../fixtures/fonts/NotoSans/NotoSans-Regular.ttf", __dir__)
  end

  let(:noto_font) { Fontisan::FontLoader.load(noto_path) }
  let(:cff2_font) { Fontisan::FontLoader.load(cff2_path) }
  let(:sample_text) { "Helo" }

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

  describe "#initialize" do
    it "initializes with font and default options" do
      subsetter = described_class.new(noto_font)

      expect(subsetter.font).to equal(noto_font)
      expect(subsetter.options[:validate]).to be true
      expect(subsetter.options[:optimize]).to be true
      expect(subsetter.options[:region_threshold]).to eq(0.01)
      expect(subsetter.validator).to be_a(Fontisan::Variation::Validator)
    end

    it "accepts custom options" do
      subsetter = described_class.new(
        noto_font, validate: false, optimize: false, region_threshold: 0.001
      )

      expect(subsetter.options[:validate]).to be false
      expect(subsetter.options[:optimize]).to be false
      expect(subsetter.options[:region_threshold]).to eq(0.001)
    end
  end

  describe "#subset_glyphs" do
    it "filters TrueType variation data and keeps outlines and metrics in sync" do
      source_cmap = cmap_for(noto_font)
      gids = sample_text.each_char.map { |ch| source_cmap.fetch(ch.ord) }.uniq.sort
      gids.unshift(0)

      subsetter = described_class.new(noto_font)
      result = subsetter.subset_glyphs(gids)
      tables = result[:tables]

      expect(result[:report][:operation]).to eq(:subset_glyphs)
      expect(result[:report][:original_glyph_count]).to eq(3884)
      expect(result[:report][:subset_glyph_count]).to be < 3884
      expect(result[:report][:gvar_updated]).to be true
      expect(result[:report][:hvar_updated]).to be true
      expect(result[:report][:mvar_updated]).to be true
      expect(result[:report][:validation][:valid]).to be true
      expect(tables.keys).to include("fvar", "avar", "STAT", "gvar", "HVAR", "MVAR")

      subset_font = Fontisan::TrueTypeFont.from_tables(tables)
      subset_cmap = cmap_for(subset_font)
      source_raw = noto_font.table_data
      defaults = axis_defaults(noto_font)
      locations = [
        { "wght" => 100, "wdth" => defaults["wdth"] },
        { "wght" => 550, "wdth" => defaults["wdth"] },
        { "wght" => 900, "wdth" => defaults["wdth"] },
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
      gids = sample_text.each_char.map { |ch| source_cmap.fetch(ch.ord) }.uniq.sort
      gids.unshift(0)

      subsetter = described_class.new(cff2_font)
      result = subsetter.subset_glyphs(gids)
      tables = result[:tables]

      expect(result[:report][:cff2_updated]).to be true
      expect(result[:report][:validation][:valid]).to be true
      expect(tables.keys).to include("CFF2", "fvar", "HVAR", "MVAR", "STAT")

      source_cs = cff2_charstrings(cff2_font.table_data("CFF2"))
      subset_cs = cff2_charstrings(tables["CFF2"])
      subset_font = Fontisan::OpenTypeFont.from_tables(tables)
      subset_cmap = cmap_for(subset_font)
      expect(subset_cs.length).to eq(Fontisan::Tables::Maxp.read(tables["maxp"]).num_glyphs)
      sample_text.each_char do |ch|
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
    it "prunes dropped axes from fvar, avar, STAT, gvar, HVAR and MVAR" do
      subsetter = described_class.new(noto_font)
      result = subsetter.subset_axes(["wght"])
      tables = result[:tables]

      expect(result[:report][:operation]).to eq(:subset_axes)
      expect(result[:report][:original_axis_count]).to eq(2)
      expect(result[:report][:subset_axis_count]).to eq(1)
      expect(result[:report][:axes_removed]).to eq(1)
      expect(result[:report][:removed_axes]).to eq(["wdth"])
      expect(result[:report][:validation][:valid]).to be true

      fvar = Fontisan::Variation::Subsetting::FvarTable.new(tables["fvar"])
      expect(fvar.axis_tags).to eq(["wght"])
      expect(Fontisan::Variation::Subsetting::GvarTable.new(tables["gvar"]).axis_count).to eq(1)
      hvar_store_offset = tables["HVAR"].byteslice(4, 4).unpack1("N")
      hvar_store = Fontisan::Variation::Subsetting::ItemVariationStore.parse(
        tables["HVAR"].byteslice(hvar_store_offset..),
      )
      expect(hvar_store.axis_count).to eq(1)
      mvar_store_offset = tables["MVAR"].byteslice(10, 2).unpack1("n")
      mvar_store = Fontisan::Variation::Subsetting::ItemVariationStore.parse(
        tables["MVAR"].byteslice(mvar_store_offset..),
      )
      expect(mvar_store.axis_count).to eq(1)
      stat_axes = Fontisan::Variation::Subsetting::StatTable.new(tables["STAT"])
        .axis_tags
      expect(stat_axes).to include("wght")
      expect(stat_axes).not_to include("wdth")

      defaults = axis_defaults(noto_font)
      source_raw = noto_font.table_data
      subset_cmap = cmap_for(noto_font)
      [100, 550, 900].each do |weight|
        source_static = Fontisan::Variation::Instancing::TrueTypeInstancer.new(
          source_raw, { "wght" => weight, "wdth" => defaults["wdth"] }
        ).call
        subset_static = Fontisan::Variation::Instancing::TrueTypeInstancer.new(
          tables, { "wght" => weight }
        ).call
        sample_text.each_char do |ch|
          gid = subset_cmap.fetch(ch.ord)
          expect(glyph_bytes(subset_static, gid))
            .to eq(glyph_bytes(source_static, gid))
          expect(advance_for(subset_static, gid))
            .to eq(advance_for(source_static, gid))
        end
      end
    end

    it "returns an error report when the font has no fvar table" do
      static_font = Fontisan::FontLoader.load(static_path)
      subsetter = described_class.new(static_font, validate: false)

      result = subsetter.subset_axes(["wght"])

      expect(result[:report][:error]).to eq("No fvar table")
    end

    it "raises when none of the requested axes exist" do
      subsetter = described_class.new(noto_font, validate: false)

      expect { subsetter.subset_axes(["xxxx"]) }
        .to raise_error(ArgumentError, /None of the requested axes/)
    end
  end

  describe "#simplify_regions" do
    it "merges similar HVAR/MVAR regions and validates the result" do
      subsetter = described_class.new(noto_font, region_threshold: 10.0)

      result = subsetter.simplify_regions
      report = result[:report]

      expect(report[:operation]).to eq(:simplify_regions)
      expect(report[:threshold]).to eq(10.0)
      expect(report[:regions_deduplicated]).to be_positive
      expect(report[:hvar_updated]).to be true
      expect(report[:validation][:valid]).to be true
    end

    it "accepts a custom threshold" do
      subsetter = described_class.new(noto_font, validate: false)

      result = subsetter.simplify_regions(threshold: 0.005)

      expect(result[:report][:threshold]).to eq(0.005)
    end
  end

  describe "#subset combined" do
    it "subsets glyphs, prunes axes, simplifies and matches source outlines" do
      source_cmap = cmap_for(noto_font)
      gids = sample_text.each_char.map { |ch| source_cmap.fetch(ch.ord) }.uniq.sort
      gids.unshift(0)

      subsetter = described_class.new(noto_font)
      result = subsetter.subset(glyphs: gids, axes: ["wght"], simplify: true)
      report = result[:report]
      tables = result[:tables]

      expect(report[:operation]).to eq(:combined_subset)
      expect(report[:steps].map { |step| step[:step] })
        .to eq(%i[subset_glyphs subset_axes simplify_regions])
      expect(report[:validation][:valid]).to be true

      subset_font = Fontisan::TrueTypeFont.from_tables(tables)
      subset_cmap = cmap_for(subset_font)
      defaults = axis_defaults(noto_font)
      source_raw = noto_font.table_data
      [100, 550, 900].each do |weight|
        source_static = Fontisan::Variation::Instancing::TrueTypeInstancer.new(
          source_raw, { "wght" => weight, "wdth" => defaults["wdth"] }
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
      gids = sample_text.each_char.map { |ch| source_cmap.fetch(ch.ord) }.uniq.sort
      gids.unshift(0)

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
