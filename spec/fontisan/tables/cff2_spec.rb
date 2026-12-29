# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Tables::Cff2 do
  describe Fontisan::Tables::Cff2::VarStore do
    def variation_store(region_axis: [0, 16384, 16384])
      region_record = region_axis.pack("s>3")
      # Header: format 1, region list offset 12, one ItemVariationData at 22.
      store = [1].pack("n") +
        [12].pack("N") +
        [1].pack("n") +
        [22].pack("N") +
        [1].pack("n") + # axisCount
        [1].pack("n") + # regionCount
        region_record +
        [2].pack("n") + # itemCount
        [0].pack("n") + # wordDeltaCount
        [1].pack("n") + # regionIndexCount
        [0].pack("n")   # regionIndexes[0]
      [store.bytesize].pack("n") + store
    end

    it "reads the length-prefixed ItemVariationStore" do
      store = described_class.read(variation_store, 0)

      expect(store.region_count(0)).to eq(1)
      expect(store.regions).to eq(
        [[{ start: 0.0, peak: 1.0, end: 1.0 }]],
      )
    end

    it "evaluates region scalars at default and explicit coordinates" do
      store = described_class.read(variation_store, 0)

      expect(store.scalars(0)).to eq([0.0])
      expect(store.scalars(0, [0.5])).to eq([0.5])
      expect(store.scalars(0, [1.0])).to eq([1.0])
    end

    it "selects no regions for an out-of-range or negative store index" do
      store = described_class.read(variation_store, 0)

      expect(store.region_count(3)).to eq(0)
      expect(store.region_count(-1)).to eq(0)
      expect(store.scalars(-1)).to eq([])
    end

    it "rejects an unsupported store format" do
      data = [2].pack("n") + [2].pack("n")

      expect { described_class.read(data, 0) }
        .to raise_error(Fontisan::CorruptedTableError,
                        /Invalid CFF2 variation store format: 2/)
    end

    it "rejects a store that runs past the table" do
      data = [32].pack("n") + [1].pack("n")

      expect { described_class.read(data, 0) }
        .to raise_error(Fontisan::CorruptedTableError,
                        /CFF2 variation store runs past the table/)
    end
  end

  describe Fontisan::Tables::Cff2::BlendState do
    it "reports no regions without a variation store" do
      state = described_class.new(nil)

      expect(state.region_count).to eq(0)
      expect(state.scalars).to eq([])
    end

    it "clamps a negative store index to zero" do
      axis = [0, 16_384, 16_384].pack("s>3")
      bytes = [1].pack("n") + [12].pack("N") + [1].pack("n") + [22].pack("N") +
        [1].pack("n") + [1].pack("n") + axis +
        [2].pack("n") + [0].pack("n") + [1].pack("n") + [0].pack("n")
      store = Fontisan::Tables::Cff2::VarStore.read(
        [bytes.bytesize].pack("n") + bytes, 0
      )
      state = described_class.new(store)

      state.set_store_index(-2)

      expect(state.region_count).to eq(1)
    end
  end

  describe Fontisan::Tables::Cff::CharString do
    it "applies CFF2 blend and vsindex to the operand stack" do
      private_dict = Fontisan::Tables::Cff::PrivateDict.new("".b)
      global_subrs = Fontisan::Tables::Cff::Index.new([0].pack("n"))
      blend_state = Fontisan::Tables::Cff2::BlendState.new(nil)
      # 10 20 2 blend rmoveto endchar: with no variation store the two base
      # operands stay and rmoveto moves to (10, 20).
      data = [139 + 10, 139 + 20, 139 + 2, 16, 21, 14].pack("C*")

      charstring = described_class.new(
        data, private_dict, global_subrs, nil,
        cff2: true, blend_state: blend_state
      )

      expect(charstring.path.first).to eq(type: :move_to, x: 10.0, y: 20.0)
      expect(charstring.blend_data).not_to be_empty
    end
  end

  describe ".read error reporting" do
    it "rejects empty data" do
      expect { described_class.read("".b) }
        .to raise_error(Fontisan::CorruptedTableError,
                        "Failed to parse CFF2 table: empty data")
    end

    it "reports a truncated header" do
      expect { described_class.read([2, 0, 5].pack("C*")) }
        .to raise_error(Fontisan::CorruptedTableError,
                        "Failed to parse CFF2 header: need 5 bytes, got 3")
    end

    it "reports a Top DICT past the table" do
      data = [2, 0, 5, 0, 99, 139 + 8, 139 + 8, 17].pack("C*")

      expect { described_class.read(data) }
        .to raise_error(Fontisan::CorruptedTableError,
                        "CFF2 Top DICT runs past the table")
    end

    it "rejects an invalid CFF2 INDEX offSize without looping" do
      data = [2, 0, 5, 0, 3, 139 + 8, 139 + 8, 17].pack("C*")
      data += [0xFFFFFFFF].pack("N")
      data += [0].pack("C")

      expect { described_class.read(data) }
        .to raise_error(Fontisan::CorruptedTableError, "invalid CFF2 offSize: 0")
    end
  end

  describe "corpus CFF2 and CID-keyed CFF fonts" do
    let(:cff2_path) do
      File.expand_path(
        "../../../corpus/fonts/source-sans-3-vf-upright-cff2/" \
        "SourceSans3VF-Upright.otf", __dir__
      )
    end
    let(:cid_path) do
      File.expand_path(
        "../../../corpus/fonts/noto-sans-jp-subset-regular-otf/" \
        "NotoSansJP-Regular.otf", __dir__
      )
    end

    it "parses the CFF2 table and draws FDArray glyphs" do
      skip "corpus not fetched" unless File.file?(cff2_path)

      font = Fontisan::FontLoader.load(cff2_path, mode: :full, lazy: true)
      cff2 = font.table("CFF2")

      expect(cff2).to be_a(described_class)
      expect(cff2.charstrings_index.count).to eq(2478)
      expect(cff2.charstrings_index(0).count).to eq(2478)
      expect(cff2.glyph_count).to eq(2478)
      expect(cff2.private_dict(0)[:blue_values]).not_to be_empty
      outline = Fontisan::OutlineExtractor.new(font).extract(0)
      expect(outline.contour_count).to eq(5)
    end

    it "draws CID-keyed CFF glyphs through their FD Private DICT" do
      skip "corpus not fetched" unless File.file?(cid_path)

      font = Fontisan::FontLoader.load(cid_path, mode: :full, lazy: true)

      expect(font.table("CFF ").cid_font?).to be true
      outline = Fontisan::OutlineExtractor.new(font).extract(0)
      expect(outline.contour_count).to eq(5)
    end
  end
end
