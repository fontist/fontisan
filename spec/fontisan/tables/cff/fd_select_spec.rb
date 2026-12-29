# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Tables::Cff::FdSelect do
  describe ".read" do
    it "reads format 0 as one FD index per glyph" do
      data = [0, 0, 1, 1, 0].pack("C*")

      expect(described_class.read(data, 0, 4)).to eq([0, 1, 1, 0])
    end

    it "reads format 0 from an offset into the table" do
      data = "xx".b + [0, 1, 2, 3].pack("C*")

      expect(described_class.read(data, 2, 3)).to eq([1, 2, 3])
    end

    it "reads format 3 ranges up to the sentinel" do
      data = [3].pack("C") +
        [2].pack("n") +
        [0, 0].pack("nC") +
        [2, 1].pack("nC") +
        [5].pack("n")

      expect(described_class.read(data, 0, 5)).to eq([0, 0, 1, 1, 1])
    end

    it "reads format 4 ranges with 32-bit glyph indices" do
      data = [4].pack("C") +
        [2].pack("N") +
        [0].pack("N") + [0].pack("n") +
        [3].pack("N") + [2].pack("n") +
        [6].pack("N")

      expect(described_class.read(data, 0, 6)).to eq([0, 0, 0, 2, 2, 2])
    end

    it "clamps ranges past the glyph count" do
      data = [3].pack("C") +
        [1].pack("n") +
        [0, 1].pack("nC") +
        [10].pack("n")

      expect(described_class.read(data, 0, 3)).to eq([1, 1, 1])
    end

    it "rejects an unknown format" do
      expect { described_class.read([2, 0, 0].pack("C*"), 0, 2) }
        .to raise_error(Fontisan::CorruptedTableError, /Invalid FDSelect format: 2/)
    end

    it "rejects a truncated format 0 payload" do
      expect { described_class.read([0, 0].pack("C*"), 0, 4) }
        .to raise_error(Fontisan::CorruptedTableError, /Unexpected end of FDSelect/)
    end
  end
end
