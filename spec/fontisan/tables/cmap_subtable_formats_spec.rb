# frozen_string_literal: true

require "spec_helper"
require "fontisan/tables/cmap"

RSpec.describe Fontisan::Tables::Cmap do
  let(:ttf_path) { font_fixture_path("NotoSans", "NotoSans-Regular.ttf") }
  let(:otf_path) { font_fixture_path("SourceSans3", "SourceSans3-Regular.otf") }

  # A format 4 subtable with the two segments (one range + the 0xFFFF
  # sentinel); each segment is [start, end, idDelta].
  def format4(segments)
    count = segments.length
    power = 2**Math.log2(count).floor
    [4, 16 + (8 * count), 0, count * 2, power * 2, Math.log2(count).floor,
     (count * 2) - (power * 2)].pack("nnnnnnn") +
      segments.map { |_, finish, _| finish }.pack("n*") +
      [0].pack("n") +
      segments.map { |start, _, _| start }.pack("n*") +
      segments.map { |_, _, delta| delta }.pack("n*") +
      Array.new(count, 0).pack("n*")
  end

  # A format 12 subtable over [start, end, startGlyph] groups.
  def format12(groups)
    [12, 0, 16 + (12 * groups.length), 0, groups.length].pack("nnNNN") +
      groups.map { |start, finish, gid| [start, finish, gid].pack("NNN") }.join
  end

  # A cmap table from [platform, encoding, subtable bytes] records.
  def cmap_table(records)
    offset = 4 + (records.length * 8)
    directory = "".b
    data = "".b
    records.each do |platform, encoding, subtable|
      directory << [platform, encoding, offset + data.bytesize].pack("nnN")
      data << subtable
    end
    [0, records.length].pack("nn") + directory + data
  end

  describe "#subtable_formats" do
    it "returns an array of format numbers from the TTF cmap" do
      font = Fontisan::FontLoader.load(ttf_path, mode: :full)
      cmap = font.table("cmap")
      formats = cmap.subtable_formats

      expect(formats).to be_an(Array)
      expect(formats).not_to be_empty
      expect(formats).to all(be_an(Integer))
      expect(formats).to eq(formats.sort.uniq)
    end

    it "includes format 4 for BMP coverage" do
      font = Fontisan::FontLoader.load(ttf_path, mode: :full)
      formats = font.table("cmap").subtable_formats
      expect(formats).to include(4)
    end

    it "works on OTF/CFF fonts" do
      font = Fontisan::FontLoader.load(otf_path, mode: :full)
      formats = font.table("cmap").subtable_formats
      expect(formats).to include(4)
    end
  end

  describe "subtable_formats and has_format_4_subtable? consistency" do
    it "agrees with has_format_4_subtable?" do
      font = Fontisan::FontLoader.load(ttf_path, mode: :full)
      cmap = font.table("cmap")
      expect(cmap.has_format_4_subtable?).to eq(cmap.subtable_formats.include?(4))
    end
  end

  describe "#best_unicode_mappings" do
    it "prefers a format 12 (0,4) subtable over a format 4 (3,1) one" do
      bmp = format4([[0x41, 0x43, (2 - 0x41) & 0xffff], [0xFFFF, 0xFFFF, 1]])
      full = format12([[0x41, 0x41, 10], [0x20021, 0x20021, 41_317]])
      cmap = described_class.read(cmap_table([[3, 1, bmp], [0, 4, full]]))

      # The legacy read-golden selection keeps (3,1) format 4.
      expect(cmap.unicode_mappings).to eq(65 => 2, 66 => 3, 67 => 4)
      # Glyph lookup and coverage use the best Unicode cmap.
      expect(cmap.best_unicode_mappings).to eq(65 => 10, 131_105 => 41_317)
    end

    it "ranks the fontTools encoding preference order among format 12 subtables" do
      unicode_full = format12([[0x41, 0x41, 10]])
      windows_full = format12([[0x41, 0x41, 99]])
      cmap = described_class.read(cmap_table([[0, 4, unicode_full], [3, 10, windows_full]]))
      expect(cmap.best_unicode_mappings).to eq(65 => 99)
    end
  end
end
