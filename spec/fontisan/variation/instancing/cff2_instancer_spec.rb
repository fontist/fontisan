# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Variation::Instancing::Cff2Instancer do
  describe "CFF2 Private DICT blend evaluation" do
    def var_store
      store = [1].pack("n") + [12].pack("N") + [1].pack("n") + [22].pack("N") +
        [1, 1].pack("nn") + [0, 16_384, 16_384].pack("s>3") +
        [1].pack("n") + [0].pack("n") + [1].pack("n") + [0].pack("n")
      Fontisan::Tables::Cff2::VarStore.read(
        [store.bytesize].pack("n") + store, 0
      )
    end

    it "decodes delta-encoded bases and applies one region scalar" do
      enc = Fontisan::Tables::Cff2::DictEncoder
      bytes = [10, 10, 5, 0, 2].map { |v| enc.encode_integer(v) }.join
      bytes << [23, 6].pack("C*") # blend, BlueValues
      dict = Fontisan::Tables::Cff::PrivateDict.new(
        bytes, cff2: true, var_store: var_store, coords: [1.0], round_blends: true
      )

      expect(dict.raw_hash[:blue_values]).to eq([15, 20])
    end

    it "keeps blended values at the default location" do
      enc = Fontisan::Tables::Cff2::DictEncoder
      bytes = [28, 73, 1].map { |v| enc.encode_integer(v) }.join
      bytes << [23, 10].pack("C*") # blend, StdHW
      dict = Fontisan::Tables::Cff::PrivateDict.new(
        bytes, cff2: true, var_store: var_store, coords: [0.0], round_blends: true
      )

      expect(dict.raw_hash[:std_hw]).to eq(28)
    end
  end

  describe "CFF2 DICT integer encoding" do
    let(:encoder) { Fontisan::Tables::Cff2::DictEncoder }

    it "round-trips negative two-byte operands" do
      [-108, -196, -364, -1131].each do |value|
        bytes = encoder.encode_integer(value)
        expect(bytes.bytesize).to eq(2)
        first, second = bytes.unpack("CC")
        decoded = -(first - 251) * 256 - second - 108
        expect(decoded).to eq(value)
      end
    end

    it "encodes positive two-byte operands" do
      first, second = encoder.encode_integer(1131).unpack("CC")
      expect((first - 247) * 256 + second + 108).to eq(1131)
    end
  end

  describe "corpus Source Sans 3 CFF2 instance" do
    let(:path) do
      File.expand_path(
        "../../../../corpus/fonts/source-sans-3-vf-upright-cff2/" \
        "SourceSans3VF-Upright.otf", __dir__
      )
    end

    it "produces a static CFF2 font with static outlines and metrics" do
      skip "corpus not fetched" unless File.file?(path)

      font = Fontisan::FontLoader.load(path, mode: :full, lazy: false)
      binary = Fontisan::Variable::Instancer.new(font).instance("wght" => 700)
      out_path = File.join(Dir.mktmpdir, "ss3-700.otf")
      File.binwrite(out_path, binary)
      static = Fontisan::FontLoader.load(out_path, mode: :full, lazy: false)

      variation = %w[fvar gvar avar HVAR VVAR MVAR STAT cvar]
      expect(static.table_data.keys & variation).to be_empty
      expect(static.has_table?("CFF2")).to be(true)
      cff2 = static.table("CFF2")
      expect(cff2.glyph_count).to eq(2478)
      expect(cff2.var_store).to be_nil
      expect(cff2.private_dict(0).raw_hash[:blue_values]).to eq(
        [-12, 0, 496, 490, 510, 522, 560, 582, 627, 652, 657, 672, 709, 734],
      )
      expect(cff2.private_dict(0).raw_hash[:std_hw]).to eq(125)
      expect(static.table("OS/2").sx_height).to eq(496)
      expect(static.table("OS/2").y_strikeout_position).to eq(297)
      expect(static.table("head").x_min).to eq(-644)
      expect(static.table("head").y_max).to eq(987)
      expect(static.table_data["GDEF"][0, 4]).to eq([1, 0].pack("nn"))

      cmap = static.table("cmap").unicode_mappings
      hmtx = static.table("hmtx")
      hmtx.parse_with_context(static.table("hhea").number_of_h_metrics,
                              static.table("maxp").num_glyphs)
      {
        "A" => [573, [-8, 0, 578, 652]],
        "H" => [674, [77, 0, 596, 652]],
        "O" => [684, [46, -12, 638, 664]],
        "a" => [527, [42, -12, 469, 508]],
        "g" => [534, [33, -211, 519, 507]],
      }.each do |char, (advance, box)|
        gid = cmap.fetch(char.ord)
        expect(hmtx.metric_for(gid)[:advance_width]).to eq(advance)
        outline = Fontisan::OutlineExtractor.new(static).extract(gid)
        expect(outline.bbox.values_at(:x_min, :y_min, :x_max, :y_max))
          .to eq(box)
      end
    end
  end
end
