# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Glyph-aware subsetting of extended tables" do
  let(:fixture_dir) { File.expand_path("../../../fixtures/subset", __dir__) }

  def load_font(name)
    Fontisan::FontLoader.load(File.join(fixture_dir, name), mode: :full,
                                                            lazy: false)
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

  def subset_font(font, glyph_ids, profile: "web")
    options = Fontisan::Subset::Options.new(profile: profile)
    Fontisan::Subset::Builder.new(font, glyph_ids, options).build
  end

  describe "vhea/vmtx/VORG/BASE (CID-keyed OTF)" do
    subject(:font) { load_font("noto-sans-jp-small.otf") }

    it "remaps vertical metrics, VORG and BASE with the subset glyph count" do
      builder = Fontisan::Subset::Builder.new(
        font, [0, 1, 2], Fontisan::Subset::Options.new(profile: "web")
      )
      bytes = builder.build
      num = builder.mapping.size

      vhea = table_from_bytes(bytes, "vhea")
      vmtx = table_from_bytes(bytes, "vmtx")
      expect(vhea).not_to be_nil
      expect(vmtx).not_to be_nil
      expect(vhea.byteslice(34, 2).unpack1("n")).to eq(num)
      expect(vmtx.bytesize).to eq(num * 4)

      vorg = table_from_bytes(bytes, "VORG")
      expect(vorg).not_to be_nil
      expect do
        Fontisan::Subset::TableStrategy::Vorg.validate(vorg, num_glyphs: num)
      end.not_to raise_error

      base = table_from_bytes(bytes, "BASE")
      expect(base).not_to be_nil
      expect do
        Fontisan::Subset::TableStrategy::Base.validate(base, num_glyphs: num)
      end.not_to raise_error
    end

    it "validates the assembled subset font" do
      builder = Fontisan::Subset::Builder.new(
        font, [0, 1, 2], Fontisan::Subset::Options.new(profile: "web")
      )
      bytes = builder.build
      Tempfile.create(["subset", ".otf"]) do |file|
        file.binmode
        file.write(bytes)
        file.flush
        loaded = Fontisan::FontLoader.load(file.path, mode: :full, lazy: false)
        expect(loaded.table("maxp").num_glyphs).to eq(builder.mapping.size)
      end
    end
  end

  describe "kern" do
    subject(:font) { load_font("kern-test.ttf") }

    it "filters and remaps format 0 kerning pairs" do
      builder = Fontisan::Subset::Builder.new(
        font, [0, 3, 4], Fontisan::Subset::Options.new(profile: "web")
      )
      bytes = builder.build
      kern = table_from_bytes(bytes, "kern")
      expect(kern).not_to be_nil
      expect do
        Fontisan::Subset::TableStrategy::Kern.validate(
          kern, num_glyphs: builder.mapping.size
        )
      end.not_to raise_error
      # Only the (3,4) pair remains; (4,5) and (0,5) referenced dropped glyph 5.
      expect(kern.byteslice(0, 2).unpack1("n")).to eq(0) # version
      expect(kern.byteslice(2, 2).unpack1("n")).to eq(1) # nTables
      expect(kern.byteslice(4, 2).unpack1("n")).to eq(0) # subtable version
      expect(kern.byteslice(6, 2).unpack1("n")).to eq(20) # subtable length
      expect(kern.byteslice(8, 2).unpack1("n")).to eq(1) # coverage
      expect(kern.byteslice(10, 2).unpack1("n")).to eq(1) # nPairs
      left = kern.byteslice(18, 2).unpack1("n")
      right = kern.byteslice(20, 2).unpack1("n")
      expect([left, right]).to eq([builder.mapping.new_id(3), builder.mapping.new_id(4)])
    end

    it "fails closed on an unsupported subtable format" do
      data = [0, 1, 0, 14, 0x0200].pack("n*") + ("\0" * 8).b
      font_with = Struct.new(:table_data).new({ "kern" => data })
      context = Fontisan::Subset::SubsetContext.new(
        font: font_with, mapping: Fontisan::Subset::GlyphMapping.new([0]),
        options: Fontisan::Subset::Options.new(profile: "web"), state: nil
      )
      expect do
        Fontisan::Subset::TableStrategy::Kern.call(
          context: context, tag: "kern", table: data,
        )
      end.to raise_error(Fontisan::SubsettingError, /unsupported kern subtable format 2/)
    end
  end

  describe "JSTF" do
    subject(:font) { load_font("jstf-test.ttf") }

    it "rebuilds JSTF with remapped extenders and subset JstfMax lookup" do
      builder = Fontisan::Subset::Builder.new(
        font, [0, 3, 5], Fontisan::Subset::Options.new(profile: "web")
      )
      bytes = builder.build
      jstf = table_from_bytes(bytes, "JSTF")
      expect(jstf).not_to be_nil
      expect do
        Fontisan::Subset::TableStrategy::Jstf.validate(
          jstf, num_glyphs: builder.mapping.size
        )
      end.not_to raise_error
    end

    it "fails closed on malformed JSTF" do
      data = [1, 0, 1, 0, 0, 0, 0, 0].pack("n*")
      expect do
        Fontisan::Subset::TableStrategy::Jstf.validate(data, num_glyphs: 2)
      end.to raise_error(Fontisan::SubsettingError, /JSTF:/)
    end
  end

  describe "MATH" do
    subject(:font) { load_font("math-test.ttf") }

    it "closes over variant/assembly glyphs and remaps MATH references" do
      builder = Fontisan::Subset::Builder.new(
        font, [0, 4], Fontisan::Subset::Options.new(profile: "web")
      )
      bytes = builder.build
      # Glyph 5 (variant) and glyph 3 (assembly part) come from closure;
      # glyph 1 (.null) stays excluded.
      expect(builder.closure).to include(0, 3, 4, 5)
      math = table_from_bytes(bytes, "MATH")
      expect(math).not_to be_nil
      expect do
        Fontisan::Subset::TableStrategy::MathTable.validate(
          math, num_glyphs: builder.mapping.size
        )
      end.not_to raise_error
      expect(math.byteslice(0, 4).unpack1("N")).to eq(0x00010000)
    end

    it "fails closed on unsupported MATH version" do
      data = [0, 2, 0, 0, 0, 0, 0, 0, 0, 0].pack("C*")
      expect do
        Fontisan::Subset::TableStrategy::MathTable.validate(data, num_glyphs: 2)
      end.to raise_error(Fontisan::SubsettingError, /MATH:/)
    end
  end

  describe "COLR/CPAL/SVG" do
    subject(:font) { load_font("color-test.ttf") }

    it "remaps COLR layer/base glyphs and filters SVG ranges" do
      builder = Fontisan::Subset::Builder.new(
        font, [0, 4], Fontisan::Subset::Options.new(profile: "web")
      )
      bytes = builder.build
      # COLR closure pulls layer glyphs 3 and 4; base 5 is dropped.
      expect(builder.closure).to include(0, 3, 4)
      expect(builder.closure).not_to include(5)

      num = builder.mapping.size
      colr = table_from_bytes(bytes, "COLR")
      expect(colr).not_to be_nil
      expect { Fontisan::Subset::TableStrategy::Colr.validate(colr, num_glyphs: num) }
        .not_to raise_error

      svg = table_from_bytes(bytes, "SVG ")
      expect(svg).not_to be_nil
      expect { Fontisan::Subset::TableStrategy::Svg.validate(svg, num_glyphs: num) }
        .not_to raise_error

      cpal = table_from_bytes(bytes, "CPAL")
      expect(cpal).to eq(font.table_data["CPAL"])
    end

    it "fails closed on COLR version 1" do
      data = [1].pack("n") + ("\0" * 12).b
      expect do
        Fontisan::Subset::TableStrategy::Colr.validate(data, num_glyphs: 2)
      end.to raise_error(Fontisan::SubsettingError, /unsupported COLR version 1/)
    end

    it "drops the table when no color glyphs remain" do
      builder = Fontisan::Subset::Builder.new(
        font, [0, 1], Fontisan::Subset::Options.new(profile: "web")
      )
      bytes = builder.build
      expect(table_from_bytes(bytes, "COLR")).to be_nil
      expect(table_from_bytes(bytes, "SVG ")).to be_nil
    end
  end

  describe "sbix" do
    subject(:font) { load_font("sbix-test.ttf") }

    it "closes over dupe targets and remaps dupe glyph IDs" do
      builder = Fontisan::Subset::Builder.new(
        font, [0, 5], Fontisan::Subset::Options.new(profile: "web")
      )
      bytes = builder.build
      expect(builder.closure).to include(0, 3, 5)
      sbix = table_from_bytes(bytes, "sbix")
      expect(sbix).not_to be_nil
      num = builder.mapping.size
      expect do
        Fontisan::Subset::TableStrategy::Sbix.validate(sbix, num_glyphs: num)
      end.not_to raise_error
      # glyph 5 is dupe -> 3; its record must reference new id of glyph 3.
      new_gid = builder.mapping.new_id(5)
      offsets = sbix.byteslice(16, (num + 1) * 4).unpack("N*")
      record = sbix.byteslice(12 + offsets[new_gid],
                              offsets[new_gid + 1] - offsets[new_gid])
      expect(record.byteslice(4, 4)).to eq("dupe")
      expect(record.byteslice(8, 2).unpack1("n")).to eq(builder.mapping.new_id(3))
    end

    it "fails closed on unsupported sbix version" do
      data = [2].pack("n") + ("\0" * 6).b
      expect do
        Fontisan::Subset::TableStrategy::Sbix.validate(data, num_glyphs: 2)
      end.to raise_error(Fontisan::SubsettingError, /unsupported sbix version 2/)
    end
  end
end
