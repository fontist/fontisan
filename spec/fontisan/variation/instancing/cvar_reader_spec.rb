# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Variation::Instancing::CvarReader do
  def cvar_table(flags:, peak:, data:, start: nil, finish: nil,
                 count_field: 1, data_offset: nil)
    coords = [peak]
    coords += [start, finish] if start
    header_size = 8 + 4 + (coords.size * 2)
    offset = data_offset || header_size
    [1, 0, count_field, offset].pack("nnnn") +
      [data.bytesize, flags].pack("nn") +
      coords.pack("s>*") + data
  end

  def all_points_data(deltas)
    if deltas.all? { |d| d.between?(-128, 127) }
      [0, deltas.size - 1].pack("CC") + deltas.pack("c*")
    else
      [0, 0x40 | (deltas.size - 1)].pack("CC") + deltas.pack("s>*")
    end
  end

  it "applies an all-points tuple weighted by the region scalar" do
    data = cvar_table(flags: 0xA000, peak: 8192,
                      data: all_points_data([10, 20, 30, 40]))
    reader = described_class.new(data, 1)

    expect(reader.deltas([0.5], 4)).to eq([10.0, 20.0, 30.0, 40.0])
    expect(reader.deltas([0.25], 4)).to eq([5.0, 10.0, 15.0, 20.0])
    expect(reader.deltas([0.0], 4)).to eq([0.0, 0.0, 0.0, 0.0])
    expect(reader.deltas([0.75], 4)).to eq([0.0, 0.0, 0.0, 0.0])
  end

  it "supports intermediate regions" do
    data = cvar_table(flags: 0xE000, peak: 8192, start: 0, finish: 16_384,
                      data: all_points_data([10, 20, 30, 40]))
    reader = described_class.new(data, 1)

    expect(reader.deltas([0.25], 4)).to eq([5.0, 10.0, 15.0, 20.0])
    expect(reader.deltas([0.75], 4)).to eq([5.0, 10.0, 15.0, 20.0])
  end

  it "supports shared and private point number subsets" do
    # Shared points [0, 2]; deltas [5, 15] for the two points.
    shared = [2, 1, 0, 2].pack("C*")
    data = [1, 0, 0x8001, 14].pack("nnnn") + [3, 0x8000].pack("nn") +
      [8192].pack("s>") + shared + [1, 5, 15].pack("C*")
    reader = described_class.new(data, 1)
    expect(reader.deltas([0.5], 4)).to eq([5.0, 0.0, 15.0, 0.0])

    private_points = [2, 1, 0, 2].pack("C*") + [1, 5, 15].pack("C*")
    data = cvar_table(flags: 0xA000, peak: 8192, data: private_points)
    reader = described_class.new(data, 1)
    expect(reader.deltas([0.5], 4)).to eq([5.0, 0.0, 15.0, 0.0])
  end

  it "applies cvt deltas through TrueTypeInstancer and drops cvar" do
    path = File.expand_path(
      "../../../fixtures/fonts/MonaSansVF/MonaSansMonoVF[wght].ttf", __dir__
    )
    font = Fontisan::FontLoader.load(path, mode: :full, lazy: false)
    tables = font.table_data.dup
    tables["cvt "] = [100, 200, 300, 400].pack("s>*")
    tables["cvar"] = cvar_table(flags: 0xA000, peak: 16_384,
                                data: all_points_data([100, 200, 300, 400]))
    space = Fontisan::Variation::Instancing::AxisSpace.new(
      tables["fvar"], tables["avar"]
    )
    location = space.validate("wght" => 550)
    scalar = space.normalize(location).first

    out = Fontisan::Variation::Instancing::TrueTypeInstancer
      .new(tables, location).call
    expected = [100, 200, 300, 400].each_with_index.map do |value, i|
      value + ((i + 1) * 100 * scalar + 0.5).floor
    end

    expect(out).not_to have_key("cvar")
    expect(out["cvt "].unpack("s>*")).to eq(expected)
  end
end
