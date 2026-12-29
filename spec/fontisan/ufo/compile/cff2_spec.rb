# frozen_string_literal: true

require "spec_helper"
require "fontisan/ufo/compile"
require_relative "../../../support/cff2_charstring_evaluator"

RSpec.describe "CFF2 table builder and Otf2Compiler" do
  let(:font) do
    f = Fontisan::Ufo::Font.new
    f.info.family_name = "Test"
    f.info.units_per_em = 1000
    f.glyphs[".notdef"] = Fontisan::Ufo::Glyph.new(name: ".notdef")

    a = Fontisan::Ufo::Glyph.new(name: "A")
    a.add_unicode(0x41)
    a.width = 600
    a.add_contour(Fontisan::Ufo::Contour.new([
                                               Fontisan::Ufo::Point.new(x: 100,
                                                                        y: 0, type: "line"),
                                               Fontisan::Ufo::Point.new(x: 100,
                                                                        y: 100, type: "offcurve"),
                                               Fontisan::Ufo::Point.new(x: 500,
                                                                        y: 100, type: "offcurve"),
                                               Fontisan::Ufo::Point.new(x: 500,
                                                                        y: 0, type: "curve"),
                                             ]))
    f.glyphs["A"] = a
    f
  end

  describe Fontisan::Ufo::Compile::Cff2 do
    it "produces a non-empty binary string" do
      bytes = described_class.build(font, glyphs: font.glyphs.values)
      expect(bytes).to be_a(String)
      expect(bytes.bytesize).to be > 0
    end

    it "starts with the CFF2 header (major=2, minor=0, headerSize=5)" do
      bytes = described_class.build(font, glyphs: font.glyphs.values)
      major, minor, header_size, = bytes.unpack("CCCn")
      expect(major).to eq(2)
      expect(minor).to eq(0)
      expect(header_size).to eq(5)
    end

    it "contains a non-empty CharStrings INDEX" do
      bytes = described_class.build(font, glyphs: font.glyphs.values)
      expect(bytes.bytesize).to be > 20
    end

    it "embeds a VariationStore when provided" do
      vs_bytes = "\x00\x01".b + "\x00" * 20
      bytes = described_class.build(font, glyphs: font.glyphs.values,
                                          variation_store: vs_bytes)
      expect(bytes).to include(vs_bytes)
      plain = described_class.build(font, glyphs: font.glyphs.values)
      expect(bytes.bytesize).to be > plain.bytesize
    end
  end

  describe "variable CFF2 build (TODO #06)" do
    let(:master_font) do
      f = Fontisan::Ufo::Font.new
      f.info.family_name = "Test"
      f.info.units_per_em = 1000
      f.glyphs[".notdef"] = Fontisan::Ufo::Glyph.new(name: ".notdef")

      a = Fontisan::Ufo::Glyph.new(name: "A")
      a.add_unicode(0x41)
      a.width = 600
      a.add_contour(Fontisan::Ufo::Contour.new([
                                                 Fontisan::Ufo::Point.new(x: 120, y: 0, type: "line"),
                                                 Fontisan::Ufo::Point.new(x: 120, y: 120, type: "offcurve"),
                                                 Fontisan::Ufo::Point.new(x: 520, y: 120, type: "offcurve"),
                                                 Fontisan::Ufo::Point.new(x: 520, y: 0, type: "curve"),
                                               ]))
      f.glyphs["A"] = a
      f
    end

    let(:axes) do
      [{ tag: "wght", min: 400, default: 400, max: 700, name_id: 256 }]
    end

    let(:builder) { Fontisan::Ufo::Compile::Cff2 }

    it "embeds a VariationStore when masters are supplied" do
      bytes = builder.build(
        font, glyphs: font.glyphs.values,
        masters: [{ font: master_font, axes: axes }], axis_count: 1
      )
      reader = Fontisan::Tables::Cff2::TableReader.new(bytes)
      reader.read_top_dict
      expect(reader.top_dict[24]).to be_positive # vstore offset
    end

    it "emits blend operators in charstrings for varying coordinates" do
      bytes = builder.build(
        font, glyphs: font.glyphs.values,
        masters: [{ font: master_font, axes: axes }], axis_count: 1
      )
      reader = Fontisan::Tables::Cff2::TableReader.new(bytes)
      reader.read_top_dict
      cs_offset = reader.top_dict[17]
      cs_index = Fontisan::Tables::Cff2::Index.read(bytes, cs_offset)
      # GID 1 is "A" — it has varying contours, so should contain blend
      a_charstring = cs_index[1]
      expect(a_charstring).to include(16.chr) # blend operator = byte 16
    end

    it "produces a static CFF2 when masters is nil" do
      static = builder.build(font, glyphs: font.glyphs.values)
      reader = Fontisan::Tables::Cff2::TableReader.new(static)
      reader.read_top_dict
      expect(reader.top_dict[24]).to be_nil # no vstore
    end
  end

  describe "Otf2Compiler end-to-end" do
    it "compiles a UFO font to OTF (CFF2) and reopens it" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "out.otf")
        Fontisan::Ufo::Compile::Otf2Compiler.new(font).compile(output_path: path)

        expect(File.exist?(path)).to be(true)
        expect(File.binread(path, 4)).to eq("OTTO")

        reopened = Fontisan::FontLoader.load(path)
        expect(reopened.has_table?("CFF2")).to be(true)
        expect(reopened.table("maxp").num_glyphs).to eq(2)
        expect(reopened.table("cmap").unicode_mappings.key?(0x41)).to be(true)
      end
    end

    it "supports Stitcher write_to with format: :otf2" do
      stitcher = Fontisan::Stitcher.new
      stitcher.add_source(:src, font)
      stitcher.include_notdef(from: :src, into: :main)
      stitcher.include_codepoints([0x41], from: :src, into: :main)

      Dir.mktmpdir do |dir|
        path = File.join(dir, "stitched.otf")
        stitcher.write_to(path, format: :otf2, subfont: :main)

        reopened = Fontisan::FontLoader.load(path)
        expect(reopened.has_table?("CFF2")).to be(true)
        expect(reopened.table("cmap").unicode_mappings.key?(0x41)).to be(true)
      end
    end
  end

  describe "variation regions and interpolation" do
    let(:evaluator) { Fontisan::SpecHelpers::Cff2CharStringEvaluator }
    let(:wght_axes) do
      [{ tag: "wght", min: 100, default: 400, max: 900, name_id: 256 }]
    end
    let(:two_axes) do
      [
        { tag: "wght", min: 100, default: 400, max: 900, name_id: 256 },
        { tag: "wdth", min: 100, default: 100, max: 200, name_id: 257 },
      ]
    end

    def triangle_font(x, y = nil, unicode: 0x41, name: "A")
      f = Fontisan::Ufo::Font.new
      f.info.family_name = "Test"
      f.info.style_name = "Regular"
      f.info.units_per_em = 1000
      f.info.version_major = 1
      f.info.version_minor = 0
      notdef = Fontisan::Ufo::Glyph.new(name: ".notdef")
      notdef.width = 500
      f.glyphs[".notdef"] = notdef

      glyph = Fontisan::Ufo::Glyph.new(name: name)
      glyph.width = 500
      glyph.add_unicode(unicode)
      y ||= x
      glyph.add_contour(Fontisan::Ufo::Contour.new([
                                                     Fontisan::Ufo::Point.new(x: 0,
                                                                              y: 0, type: "line"),
                                                     Fontisan::Ufo::Point.new(x: x,
                                                                              y: 0, type: "line"),
                                                     Fontisan::Ufo::Point.new(x: x,
                                                                              y: y, type: "line"),
                                                   ]))
      f.glyphs[name] = glyph
      f
    end

    def build_cff2(font, masters: nil, axis_count: nil, axes: nil,
                   subroutinize: true)
      Fontisan::Ufo::Compile::Cff2.build(
        font, glyphs: font.glyphs.values, masters: masters,
              axis_count: axis_count, axes: axes,
              subroutinize: subroutinize
      )
    end

    def glyph_charstring(cff2_bytes, font, name)
      sections = evaluator.read_sections(cff2_bytes)
      index = font.glyphs.keys.index(name)
      [sections[:charstrings][index], sections]
    end

    def outline_path(cff2_bytes, font, name, scalars)
      charstring, sections = glyph_charstring(cff2_bytes, font, name)
      evaluator.evaluate(charstring,
                         global_subrs: sections[:global_subrs],
                         region_scalars: scalars)[:path]
    end

    it "derives regions from negative and positive master locations" do
      default = triangle_font(100)
      light = triangle_font(80)
      bold = triangle_font(120)
      masters = [
        { font: light, location: { "wght" => -1.0 } },
        { font: bold, location: { "wght" => 1.0 } },
      ]

      bytes = build_cff2(default, masters: masters, axis_count: 1,
                                  axes: wght_axes)
      regions = evaluator.read_regions(bytes)

      expect(regions[:axis_count]).to eq(1)
      expect(regions[:regions]).to eq(
        [
          [{ start: -1.0, peak: -1.0, end: 0.0 }],
          [{ start: 0.0, peak: 1.0, end: 1.0 }],
        ],
      )
      # Standard CFF2 VariationStore parses through TableReader too
      reader = Fontisan::Tables::Cff2::TableReader.new(bytes)
      store = reader.read_variable_store
      expect(store[:regions].size).to eq(2)
      expect(store[:regions].first[:axis_count]).to eq(1)
    end

    it "splits support boxes for intermediate masters on one axis" do
      default = triangle_font(100)
      mid = triangle_font(140)
      bold = triangle_font(180)
      masters = [
        { font: mid, location: { "wght" => 0.5 } },
        { font: bold, location: { "wght" => 1.0 } },
      ]

      bytes = build_cff2(default, masters: masters, axis_count: 1,
                                  axes: wght_axes)
      expect(evaluator.read_regions(bytes)[:regions]).to eq(
        [
          [{ start: 0.0, peak: 0.5, end: 1.0 }],
          [{ start: 0.5, peak: 1.0, end: 1.0 }],
        ],
      )
    end

    it "interpolates intermediate masters correctly at test locations" do
      default = triangle_font(100)
      mid = triangle_font(140)
      bold = triangle_font(180)
      masters = [
        { font: mid, location: { "wght" => 0.5 } },
        { font: bold, location: { "wght" => 1.0 } },
      ]
      bytes = build_cff2(default, masters: masters, axis_count: 1,
                                  axes: wght_axes)
      model = Fontisan::Ufo::Compile::Cff2Regions.build(
        masters, axis_count: 1, axes: wght_axes
      )[:model]

      expected = { 0.0 => 100, 0.25 => 120, 0.5 => 140, 0.75 => 160,
                   1.0 => 180 }
      expected.each do |location, x|
        scalars = model.scalars([location])
        path = outline_path(bytes, default, "A", scalars)
        expect(path[1][:x]).to be_within(0.01).of(x)
        expect(path[2][:y]).to be_within(0.01).of(x)
      end
    end

    it "builds multi-axis regions with inactive axes zeroed" do
      default = triangle_font(100, 100)
      wght_master = triangle_font(120, 100)
      wdth_master = triangle_font(100, 140)
      both_master = triangle_font(140, 180)
      masters = [
        { font: wght_master, location: { "wght" => 1.0 } },
        { font: wdth_master, location: { "wdth" => 1.0 } },
        {
          font: both_master,
          location: { "wght" => 1.0, "wdth" => 1.0 },
        },
      ]
      bytes = build_cff2(default, masters: masters, axis_count: 2,
                                  axes: two_axes)
      regions = evaluator.read_regions(bytes)

      expect(regions[:axis_count]).to eq(2)
      expect(regions[:regions]).to eq(
        [
          [
            { start: 0.0, peak: 1.0, end: 1.0 },
            { start: 0.0, peak: 0.0, end: 0.0 },
          ],
          [
            { start: 0.0, peak: 0.0, end: 0.0 },
            { start: 0.0, peak: 1.0, end: 1.0 },
          ],
          [
            { start: 0.0, peak: 1.0, end: 1.0 },
            { start: 0.0, peak: 1.0, end: 1.0 },
          ],
        ],
      )
    end

    it "interpolates multi-axis masters correctly at test locations" do
      default = triangle_font(100, 100)
      wght_master = triangle_font(120, 100)
      wdth_master = triangle_font(100, 140)
      both_master = triangle_font(140, 180)
      masters = [
        { font: wght_master, location: { "wght" => 1.0 } },
        { font: wdth_master, location: { "wdth" => 1.0 } },
        {
          font: both_master,
          location: { "wght" => 1.0, "wdth" => 1.0 },
        },
      ]
      bytes = build_cff2(default, masters: masters, axis_count: 2,
                                  axes: two_axes)
      model = Fontisan::Ufo::Compile::Cff2Regions.build(
        masters, axis_count: 2, axes: two_axes
      )[:model]

      at_default = outline_path(bytes, default, "A", model.scalars([0.0, 0.0]))
      expect(at_default[2]).to include(x: 100.0, y: 100.0)

      at_mid = outline_path(bytes, default, "A", model.scalars([0.5, 0.5]))
      expect(at_mid[1][:x]).to be_within(0.01).of(115.0)
      expect(at_mid[2][:x]).to be_within(0.01).of(115.0)
      expect(at_mid[2][:y]).to be_within(0.01).of(130.0)

      at_corner = outline_path(bytes, default, "A", model.scalars([1.0, 1.0]))
      expect(at_corner[2][:x]).to be_within(0.01).of(140.0)
      expect(at_corner[2][:y]).to be_within(0.01).of(180.0)
    end

    it "deduplicates equivalent master locations keeping the first master" do
      default = triangle_font(100)
      first = triangle_font(120)
      second = triangle_font(300)
      masters = [
        { font: first, location: { "wght" => 1.0 } },
        { font: second, location: { "wght" => 1.0 } },
      ]
      bytes = build_cff2(default, masters: masters, axis_count: 1,
                                  axes: wght_axes)

      expect(evaluator.read_regions(bytes)[:regions].size).to eq(1)
      path = outline_path(bytes, default, "A", [1.0])
      expect(path[1][:x]).to be_within(0.01).of(120.0)
      expect(path[2][:x]).to be_within(0.01).of(120.0)
    end

    it "exposes normalized master regions through variation_regions" do
      masters = [{ font: :bold, location: { "wght" => 1.0 } }]
      expect(
        Fontisan::Ufo::Compile::Cff2.variation_regions(
          masters, 1, axes: wght_axes
        ),
      ).to eq([[{ start: 0.0, peak: 1.0, end: 1.0 }]])
    end

    it "builds a standard ItemVariationStore from master locations" do
      store = Fontisan::Ufo::Compile::Cff2.build_variation_store(
        [{ font: :bold, location: { "wght" => 0.5 } }], 1,
        axes: wght_axes
      )
      expect(store.byteslice(0, 2).unpack1("n")).to eq(1) # format
      expect(store.byteslice(12, 4).unpack("n2")).to eq([1, 1])
      # axis triple: start 0, peak 0.5 (0x2000), end 1 (0x4000)
      expect(store.byteslice(16, 6).unpack("s>3"))
        .to eq([0, 0x2000, 0x4000])
    end
  end

  describe "charstring subroutinization" do
    let(:evaluator) { Fontisan::SpecHelpers::Cff2CharStringEvaluator }
    let(:wght_axes) do
      [{ tag: "wght", min: 100, default: 400, max: 900, name_id: 256 }]
    end

    def triangle_font(x, names: %w[A], base_unicode: 0x41)
      f = Fontisan::Ufo::Font.new
      f.info.family_name = "Test"
      f.info.style_name = "Regular"
      f.info.units_per_em = 1000
      f.info.version_major = 1
      f.info.version_minor = 0
      notdef = Fontisan::Ufo::Glyph.new(name: ".notdef")
      notdef.width = 500
      f.glyphs[".notdef"] = notdef
      names.each_with_index do |name, idx|
        glyph = Fontisan::Ufo::Glyph.new(name: name)
        glyph.width = 500
        glyph.add_unicode(base_unicode + idx)
        glyph.add_contour(Fontisan::Ufo::Contour.new([
                                                       Fontisan::Ufo::Point.new(x: 10,
                                                                                y: 0, type: "line"),
                                                       Fontisan::Ufo::Point.new(x: x,
                                                                                y: 0, type: "line"),
                                                       Fontisan::Ufo::Point.new(x: x,
                                                                                y: 100, type: "line"),
                                                       Fontisan::Ufo::Point.new(x: 0,
                                                                                y: 100, type: "line"),
                                                     ]))
        f.glyphs[name] = glyph
      end
      f
    end

    it "populates the GlobalSubr INDEX and shrinks variable CFF2 output" do
      default = triangle_font(100, names: %w[A B C])
      bold = triangle_font(140, names: %w[A B C])
      masters = [{ font: bold, location: { "wght" => 1.0 } }]

      subr_bytes = Fontisan::Ufo::Compile::Cff2.build(
        default, glyphs: default.glyphs.values, masters: masters,
                 axis_count: 1, axes: wght_axes
      )
      plain_bytes = Fontisan::Ufo::Compile::Cff2.build(
        default, glyphs: default.glyphs.values, masters: masters,
                 axis_count: 1, axes: wght_axes, subroutinize: false
      )

      subr_sections = evaluator.read_sections(subr_bytes)
      plain_sections = evaluator.read_sections(plain_bytes)
      expect(subr_sections[:global_subrs]).not_to be_empty
      expect(plain_sections[:global_subrs]).to be_empty
      expect(subr_bytes.bytesize).to be < plain_bytes.bytesize
      expect(subr_sections[:charstrings].join.b).to include("\x1d".b)

      model = Fontisan::Ufo::Compile::Cff2Regions.build(
        masters, axis_count: 1, axes: wght_axes
      )[:model]
      scalars = model.scalars([0.5])
      glyphs = default.glyphs.values
      subr_sections[:charstrings].each_with_index do |charstring, idx|
        plain = plain_sections[:charstrings][idx]
        expect(
          evaluator.evaluate(charstring,
                             global_subrs: subr_sections[:global_subrs],
                             region_scalars: scalars),
        ).to eq(
          evaluator.evaluate(plain, region_scalars: scalars),
        )
      end
      expect(glyphs.size).to eq(4)
    end

    it "subroutinizes static CFF2 output and preserves outlines" do
      static = triangle_font(100, names: %w[A B C])
      subr_bytes = Fontisan::Ufo::Compile::Cff2.build(
        static, glyphs: static.glyphs.values
      )
      plain_bytes = Fontisan::Ufo::Compile::Cff2.build(
        static, glyphs: static.glyphs.values, subroutinize: false
      )

      subr_sections = evaluator.read_sections(subr_bytes)
      plain_sections = evaluator.read_sections(plain_bytes)
      expect(subr_sections[:global_subrs]).not_to be_empty
      expect(subr_bytes.bytesize).to be < plain_bytes.bytesize
      subr_sections[:charstrings].each_with_index do |charstring, idx|
        expect(
          evaluator.evaluate(charstring,
                             global_subrs: subr_sections[:global_subrs]),
        ).to eq(
          evaluator.evaluate(plain_sections[:charstrings][idx]),
        )
      end
    end
  end
end
