# frozen_string_literal: true

require "spec_helper"
require "stringio"

RSpec.describe Fontisan::Subset::TableStrategy::Cff do
  let(:fixture_dir) { File.expand_path("../../../fixtures/subset", __dir__) }
  let(:cid_path) { File.join(fixture_dir, "noto-sans-jp-small.otf") }
  let(:cff2_path) { File.join(fixture_dir, "cff2-small.otf") }

  def load_font(path)
    Fontisan::FontLoader.load(path, mode: :full, lazy: false)
  end

  def table_from_bytes(bytes, tag)
    num_tables = bytes.byteslice(4, 2).unpack1("n")
    num_tables.times do |i|
      off = 12 + (i * 16)
      next unless bytes.byteslice(off, 4) == tag

      table_off = bytes.byteslice(off + 8, 4).unpack1("N")
      table_len = bytes.byteslice(off + 12, 4).unpack1("N")
      return bytes.byteslice(table_off, table_len)
    end
    nil
  end

  def cff_fd_subrs(raw, fd)
    priv = fd.private
    return nil unless priv.is_a?(Array) && priv.size == 2

    size, offset = priv
    return nil unless size.to_i.positive?

    bytes = raw.byteslice(offset, size)
    pd = Fontisan::Tables::Cff::PrivateDict.new(bytes)
    rel = pd.subrs
    return nil unless rel.to_i.positive?

    abs = offset + rel
    io = StringIO.new(raw)
    io.set_encoding(Encoding::BINARY)
    io.seek(abs)
    Fontisan::Tables::Cff::Index.new(io, start_offset: abs).count
  end

  def cff2_local_subrs_count(cff2, raw)
    fd = cff2.font_dicts.first
    return nil unless fd

    priv = fd[18]
    return nil unless priv.is_a?(Array) && priv.size == 2

    size, offset = priv
    return nil unless size.to_i.positive?

    entries = Fontisan::Subset::TableStrategy::RawBytes.dict_entries(
      raw.byteslice(offset, size), "CFF2", cff2: true
    )
    subrs = entries.reverse.find { |entry| entry.operator == 19 }
    return nil unless subrs && subrs.operands.size == 1

    rel = subrs.operands.first
    return nil unless rel.to_i.positive?

    Fontisan::Tables::Cff2::Index.read(raw, offset + rel).count
  end

  it "natively subsets CID-keyed CFF preserving charstrings, charset, FDArray and FDSelect" do
    font = load_font(cid_path)
    source_cff = Fontisan::Tables::Cff.read(font.table_data["CFF "])
    source_fds = source_cff.font_dicts(0)

    builder = Fontisan::Subset::Builder.new(
      font, [0, 1, 2, 3], Fontisan::Subset::Options.new(profile: "web")
    )
    bytes = builder.build
    cff_bytes = table_from_bytes(bytes, "CFF ")
    out = Fontisan::Tables::Cff.read(cff_bytes)

    expect(out.font_count).to eq(1)
    expect(out.top_dict(0).cid_font?).to be true
    expect(out.charstrings_index(0).count).to eq(builder.mapping.size)
    expect(out.charset(0).glyph_names.size).to eq(builder.mapping.size)
    expect(out.font_dicts(0).size).to eq(source_fds.size)
    expect(out.fd_select(0).size).to eq(builder.mapping.size)

    source_names = source_cff.charset(0).glyph_names
    expected_names = builder.mapping.old_ids.map { |old| source_names[old] }
    expect(out.charset(0).glyph_names).to eq(expected_names)

    source_cs = source_cff.charstrings_index(0)
    out_cs = out.charstrings_index(0)
    builder.mapping.each do |old_gid, new_gid|
      expect(out_cs[new_gid]).to eq(source_cs[old_gid])
    end
  end

  it "preserves per-FD local subr INDEXes and Private DICT data" do
    font = load_font(cid_path)
    source_raw = font.table_data["CFF "]
    source_cff = Fontisan::Tables::Cff.read(source_raw)
    source_counts = source_cff.font_dicts(0).map do |fd|
      cff_fd_subrs(source_raw, fd)
    end

    builder = Fontisan::Subset::Builder.new(
      font, [0, 1, 2, 3], Fontisan::Subset::Options.new(profile: "web")
    )
    out_raw = table_from_bytes(builder.build, "CFF ")
    out_cff = Fontisan::Tables::Cff.read(out_raw)
    out_counts = out_cff.font_dicts(0).map do |fd|
      cff_fd_subrs(out_raw, fd)
    end
    expect(out_counts).to eq(source_counts)
    expect(out_counts.compact).not_to be_empty
  end

  it "fails closed on a truncated CFF table" do
    expect do
      described_class.validate("\x01\x00\x04\x04".b, num_glyphs: 2)
    end.to raise_error(Fontisan::SubsettingError, /CFF /)
  end

  describe "CFF2 parity" do
    it "subsets CFF2 preserving local subrs and validates the result" do
      font = load_font(cff2_path)
      source = Fontisan::Tables::Cff2.read(font.table_data["CFF2"])
      source_subrs = cff2_local_subrs_count(source, font.table_data["CFF2"])

      builder = Fontisan::Subset::Builder.new(
        font, [0, 1, 2, 3], Fontisan::Subset::Options.new(profile: "web")
      )
      bytes = builder.build
      cff2_bytes = table_from_bytes(bytes, "CFF2")
      expect(cff2_bytes).not_to be_nil
      out = Fontisan::Tables::Cff2.read(cff2_bytes)

      expect(out.glyph_count).to eq(builder.mapping.size)
      expect(out.font_dicts.size).to eq(source.font_dicts.size)
      expect(cff2_local_subrs_count(out, cff2_bytes)).to eq(source_subrs)
      expect(source_subrs).not_to be_nil
    end

    it "fails closed on malformed CFF2" do
      data = "\x02\x00\x05\x00\x0b".b
      table_obj = Struct.new(:raw_data).new(data)
      font = Struct.new(:table_data, :table_obj) do
        def table(_tag) = table_obj
      end.new({ "CFF2" => data }, table_obj)
      context = Fontisan::Subset::SubsetContext.new(
        font: font, mapping: Fontisan::Subset::GlyphMapping.new([0]),
        options: Fontisan::Subset::Options.new(profile: "web"), state: nil
      )
      expect do
        Fontisan::Subset::TableStrategy::Cff2.call(context: context, tag: "CFF2", table: nil)
      end.to raise_error(Fontisan::SubsettingError, /CFF2/)
    end
  end
end
