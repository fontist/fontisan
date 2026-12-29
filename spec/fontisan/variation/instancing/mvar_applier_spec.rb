# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Variation::Instancing::MvarApplier do
  def item_variation_store(deltas)
    region_list = [1, 1].pack("nn") + [0, 16_384, 16_384].pack("s>3")
    data_offset = 12 + region_list.bytesize
    header = [1].pack("n") + [12].pack("N") + [1].pack("n") +
      [data_offset].pack("N") + region_list
    data = [deltas.size].pack("n") + [1].pack("n") +
      [1].pack("n") + [0].pack("n") + deltas.pack("s>*")
    header + data
  end

  def mvar(tags, deltas)
    records = tags.each_with_index.map do |tag, i|
      tag.b.ljust(4, "\0".b) + [0, i].pack("nn")
    end.join
    store = item_variation_store(deltas)
    store_offset = 12 + records.bytesize
    [1, 0, 0, 8, tags.size, store_offset].pack("nnnnnn") + records + store
  end

  def os2_table(version: 2)
    data = ("\0" * 96).b
    data[0, 2] = [version].pack("n")
    data[28, 2] = [300].pack("s>") # yStrikeoutPosition
    data[68, 6] = [800, -200, 100].pack("s>3")
    data[86, 2] = [500].pack("s>") # sxHeight
    data
  end

  let(:os2) { os2_table }
  let(:hhea) do
    data = ("\0" * 36).b
    data[4, 6] = [800, -200, 100].pack("s>3")
    data
  end
  let(:post) do
    data = ("\0" * 32).b
    data[8, 4] = [-100, 50].pack("s>2")
    data
  end
  let(:tables) do
    { "OS/2" => os2, "hhea" => hhea, "post" => post }
  end

  it "applies OS/2, hhea and post deltas at a non-default location" do
    data = mvar(%w[xhgt stro hasc hcof unds undo], [20, -10, 50, 5, 3, -4])
    described_class.new(data).apply(tables, [1.0])

    expect(tables["OS/2"][86, 2].unpack1("s>")).to eq(520)
    expect(tables["OS/2"][28, 2].unpack1("s>")).to eq(290)
    expect(tables["OS/2"][68, 2].unpack1("s>")).to eq(850)
    expect(tables["post"][10, 2].unpack1("s>")).to eq(53)
    expect(tables["post"][8, 2].unpack1("s>")).to eq(-104)
    expect(tables["hhea"][22, 2].unpack1("s>")).to eq(5)
    expect(tables["hhea"][4, 2].unpack1("s>")).to eq(850)
  end

  it "keeps hhea metrics untouched when they were not synced with OS/2" do
    tables["hhea"][4, 6] = [900, -200, 100].pack("s>3")
    data = mvar(%w[hasc], [50])
    described_class.new(data).apply(tables, [1.0])

    expect(tables["OS/2"][68, 2].unpack1("s>")).to eq(850)
    expect(tables["hhea"][4, 2].unpack1("s>")).to eq(900)
  end

  it "ignores unknown tags and OS/2 v0 tables for xHeight" do
    tables["OS/2"] = os2_table(version: 0)[0, 78]
    original = tables["OS/2"].dup
    data = mvar(%w[xhgt xxxx], [20, 30])
    described_class.new(data).apply(tables, [1.0])

    expect(tables["OS/2"]).to eq(original)
  end

  it "applies no delta at the default location" do
    data = mvar(%w[xhgt stro], [20, -10])
    original = tables.transform_values(&:dup)
    described_class.new(data).apply(tables, [0.0])

    expect(tables["OS/2"]).to eq(original["OS/2"])
    expect(tables["post"]).to eq(original["post"])
  end
end
