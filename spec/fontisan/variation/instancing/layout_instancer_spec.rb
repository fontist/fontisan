# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Variation::Instancing::LayoutInstancer do
  def store_bytes(deltas)
    region_list = [1, 1].pack("nn") + [0, 16_384, 16_384].pack("s>3")
    data_offset = 12 + region_list.bytesize
    [1].pack("n") + [12].pack("N") + [1].pack("n") +
      [data_offset].pack("N") + region_list +
      [deltas.size].pack("n") + [1].pack("n") +
      [1].pack("n") + [0].pack("n") + deltas.pack("s>*")
  end

  def wrap_gpos(lookup_type, subtable)
    lookup = [lookup_type, 0, 1, 8].pack("nnnn") + subtable
    lookup_list = [1, 4].pack("nn") + lookup
    [1, 0, 0, 0, 10].pack("nnnnn") + lookup_list
  end

  describe Fontisan::Variation::Instancing::GposVariationResolver do
    let(:store) do
      Fontisan::Variation::Instancing::ItemVariationStore
        .read(store_bytes([25, -25, 15]), 0)
    end

    it "resolves a SinglePos VariationIndex value record" do
      subtable = [1, 0, 0x0044].pack("nnn") + [100, 10].pack("s>n") +
        [0, 0, 0x8000].pack("nnn")
      data = wrap_gpos(1, subtable)
      out = described_class.new(data, store, [1.0]).resolve

      expect(out[28, 2].unpack1("s>")).to eq(125)
      expect(out[30, 2].unpack1("n")).to eq(0)
    end

    it "resolves a PairPos format 1 ValueRecord relative to its PairSet" do
      pair_set = [1, 5].pack("nn") + [40, 8].pack("s>n") +
        [0, 1, 0x8000].pack("nnn")
      subtable = [1, 0, 0x0044, 0, 1, 12].pack("nnnnnn") + pair_set
      data = wrap_gpos(2, subtable)
      out = described_class.new(data, store, [1.0]).resolve

      pair_set_abs = 14 + 8 + 12
      expect(out[pair_set_abs + 4, 2].unpack1("s>")).to eq(15)
      expect(out[pair_set_abs + 6, 2].unpack1("n")).to eq(0)
    end

    it "resolves a CursivePos Anchor format 3 device" do
      anchor = [3, 10, 20, 0, 10].pack("n5") + [0, 2, 0x8000].pack("nnn")
      subtable = [1, 0, 1, 10, 0].pack("nnnnn") + anchor
      data = wrap_gpos(3, subtable)
      out = described_class.new(data, store, [1.0]).resolve

      anchor_abs = 14 + 8 + 10
      expect(out[anchor_abs + 4, 2].unpack1("s>")).to eq(35)
      expect(out[anchor_abs + 8, 2].unpack1("n")).to eq(0)
    end
  end

  describe Fontisan::Variation::Instancing::FeatureVariationResolver do
    def feature_variations_table
      script_list = "#{[1].pack('n')}DFLT#{[8].pack('n')}#{[0, 0].pack('nn')}"
      feature = [0, 1, 0].pack("nnn")
      feature_list = "#{[1].pack('n')}liga#{[8].pack('n')}#{feature}"
      lookup_list = [0].pack("n")
      script_off = 14
      feature_off = script_off + script_list.bytesize
      lookup_off = feature_off + feature_list.bytesize
      fv_off = lookup_off + lookup_list.bytesize
      condition = [1, 0, 0, 8192].pack("nnnn")
      condition_set = [1].pack("n") + [6].pack("N") + condition
      alternate = [0, 1, 7].pack("nnn")
      substitution = [0x00010000].pack("N") + [1].pack("n") +
        [0, 12].pack("nN") + alternate
      fv = [1, 0, 1].pack("nnN") +
        [16, 30].pack("NN") + condition_set + substitution
      [1, 1, script_off, feature_off, lookup_off].pack("nnnnn") +
        [fv_off].pack("N") + script_list + feature_list + lookup_list + fv
    end

    def feature_lookups(data)
      feature_off = data[6, 2].unpack1("n")
      feature_table = feature_off + data[feature_off + 6, 2].unpack1("n")
      data[feature_table + 4, 2].unpack1("n")
    end

    it "applies the first matching FeatureTableSubstitution" do
      table = feature_variations_table
      out = described_class.new(table, [0.25]).resolve

      expect(out[0, 4]).to eq([1, 0].pack("nn"))
      expect(feature_lookups(out)).to eq(7)
    end

    it "keeps the default features when no condition matches" do
      table = feature_variations_table
      out = described_class.new(table, [0.75]).resolve

      expect(out[0, 4]).to eq([1, 0].pack("nn"))
      expect(feature_lookups(out)).to eq(0)
    end
  end

  describe Fontisan::Variation::Instancing::GdefRewriter do
    it "resolves variation-indexed ligature carets and drops the store" do
      coverage = [1, 1, 0].pack("nnn")
      caret = [3, 300].pack("ns>") + [6].pack("n") + [0, 0, 0x8000].pack("nnn")
      lig_glyph = [1, 4].pack("nn") + caret
      lig_caret = [6, 1, 12].pack("nnn") + coverage + lig_glyph
      store = store_bytes([50])
      store_offset = 18 + lig_caret.bytesize
      gdef = [0x00010003].pack("N") + [0, 0, 18, 0, 0].pack("nnnnn") +
        [store_offset].pack("N") + lig_caret + store
      rewriter = described_class.new(gdef, [1.0])
      out = rewriter.rewrite(rewriter.variation_store)

      expect(out[0, 4]).to eq([1, 0].pack("nn"))
      expect(out.bytesize).to be < gdef.bytesize
      lig_off = out[8, 2].unpack1("n")
      lig_glyph_abs = lig_off + out[lig_off + 4, 2].unpack1("n")
      caret_abs = lig_glyph_abs + out[lig_glyph_abs + 2, 2].unpack1("n")
      expect(out[caret_abs, 2].unpack1("n")).to eq(1)
      expect(out[caret_abs + 2, 2].unpack1("s>")).to eq(350)
    end
  end

  describe "corpus Source Sans 3 TrueType instance" do
    let(:path) do
      File.expand_path(
        "../../../../corpus/fonts/source-sans-3-vf-upright-ttf/" \
        "SourceSans3VF-Upright.ttf", __dir__
      )
    end

    it "resolves GDEF/GPOS variation data and MVAR metrics" do
      skip "corpus not fetched" unless File.file?(path)

      font = Fontisan::FontLoader.load(path, mode: :full, lazy: false)
      tables = Fontisan::Variation::Instancing::TrueTypeInstancer
        .new(font.table_data, "wght" => 700).call
      expect(tables.keys & %w[fvar gvar avar HVAR VVAR MVAR STAT cvar])
        .to be_empty
      expect(tables["OS/2"][86, 2].unpack1("s>")).to eq(496)
      expect(tables["OS/2"][28, 2].unpack1("s>")).to eq(297)
      expect(tables["GDEF"][0, 4]).to eq([1, 0].pack("nn"))

      out_path = File.join(Dir.mktmpdir, "ss3-700.ttf")
      File.binwrite(out_path, Fontisan::FontWriter.write_font(tables))
      static = Fontisan::FontLoader.load(out_path, mode: :full, lazy: false)
      cmap = static.table("cmap").unicode_mappings
      pairs = static.table("GPOS").kern_pairs(
        glyph_count: static.table("maxp").num_glyphs.to_i,
        gdef: static.table_data["GDEF"],
      )
      expect(pairs[[cmap.fetch("A".ord), cmap.fetch("V".ord)]]).to eq(-18)
      expect(pairs[[cmap.fetch("T".ord), cmap.fetch("o".ord)]]).to eq(-76)
      expect(pairs[[cmap.fetch("comma".ord), cmap.fetch("t".ord)]]).to eq(-10)
    end
  end
end
