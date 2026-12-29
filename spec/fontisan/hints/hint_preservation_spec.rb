# frozen_string_literal: true

require "spec_helper"
require "securerandom"

RSpec.describe "Hinting preservation" do
  let(:tmpdir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(tmpdir) if File.exist?(tmpdir) }

  def simple_contour
    points = [
      Fontisan::Ufo::Point.new(x: 0, y: 0, type: "line"),
      Fontisan::Ufo::Point.new(x: 0, y: 700, type: "line"),
      Fontisan::Ufo::Point.new(x: 500, y: 700, type: "line"),
      Fontisan::Ufo::Point.new(x: 500, y: 0, type: "line"),
    ]
    Fontisan::Ufo::Contour.new(points)
  end

  def build_ufo(simple_instructions:, composite_instructions:)
    ufo = Fontisan::Ufo::Font.new
    ufo.info.units_per_em = 1000
    ufo.info.family_name = "HintPreserve"
    ufo.info.postscript_font_name = "HintPreserve-Regular"

    notdef = Fontisan::Ufo::Glyph.new(name: ".notdef")
    notdef.width = 500
    notdef.add_contour(simple_contour)
    notdef.tt_instructions = simple_instructions
    ufo.layers.default_layer.add(notdef)

    base = Fontisan::Ufo::Glyph.new(name: "A")
    base.width = 500
    base.add_unicode(0x41)
    base.add_contour(simple_contour)
    base.tt_instructions = simple_instructions
    ufo.layers.default_layer.add(base)

    composite = Fontisan::Ufo::Glyph.new(name: "Aacute")
    composite.width = 500
    composite.add_unicode(0xC1)
    composite.add_component(Fontisan::Ufo::Component.new(
                              base_glyph: "A",
                              transformation: Fontisan::Ufo::Transformation.new(e: 10, f: 20),
                            ))
    composite.tt_instructions = composite_instructions
    ufo.layers.default_layer.add(composite)
    ufo
  end

  def load_glyph(font, gid)
    glyf = font.table("glyf")
    loca = font.table("loca")
    head = font.table("head")
    maxp = font.table("maxp")
    loca.parse_with_context(head.index_to_loc_format, maxp.num_glyphs)
    glyf.glyph_for(gid, loca, head)
  end

  describe "TrueType glyph instructions" do
    let(:simple_instructions) { [0xB0, 0x01, 0x21].pack("C*") }
    let(:composite_instructions) { [0xB0, 0x02, 0x20].pack("C*") }

    it "survives read -> UFO -> write for simple and composite glyphs" do
      ufo = build_ufo(simple_instructions: simple_instructions,
                      composite_instructions: composite_instructions)
      path = File.join(tmpdir, "hinted.ttf")
      Fontisan::Ufo::Compile::TtfCompiler.new(ufo).compile(output_path: path)
      font = Fontisan::FontLoader.load(path)

      cmap = font.table("cmap").unicode_mappings
      a_gid = cmap.fetch(0x41)
      acute_gid = cmap.fetch(0xC1)

      a = load_glyph(font, a_gid)
      acute = load_glyph(font, acute_gid)
      expect(a.instructions).to eq(simple_instructions)
      expect(acute.instructions).to eq(composite_instructions)

      converted = Fontisan::Ufo::Convert::FromBinData.convert(font)
      converted_a = converted.glyphs.values.find do |g|
        g.unicodes.include?(0x41)
      end
      converted_acute = converted.glyphs.values.find do |g|
        g.unicodes.include?(0xC1)
      end
      expect(converted_a.tt_instructions).to eq(simple_instructions)
      expect(converted_acute.tt_instructions)
        .to eq(composite_instructions)

      round_path = File.join(tmpdir, "roundtrip.ttf")
      Fontisan::Ufo::Compile::TtfCompiler.new(converted)
        .compile(output_path: round_path)
      round_font = Fontisan::FontLoader.load(round_path)
      round_cmap = round_font.table("cmap").unicode_mappings
      expect(load_glyph(round_font, round_cmap.fetch(0x41)).instructions)
        .to eq(simple_instructions)
      expect(load_glyph(round_font, round_cmap.fetch(0xC1)).instructions)
        .to eq(composite_instructions)
    end
  end

  describe "CFF hint data" do
    let(:hinted_charstring) do
      [139, 203, 1, 19, 0x80, 20, 0x80, 14].pack("C*")
    end
    let(:plain_charstring) { [14].pack("C*") }
    let(:private_entries) do
      {
        blue_values: [-20, 0, 700, 720],
        other_blues: [-200, -180],
        std_hw: 80,
        std_vw: 90,
        stem_snap_h: [70, 80],
      }
    end

    def build_cff_ufo
      ufo = Fontisan::Ufo::Font.new
      ufo.info.units_per_em = 1000
      ufo.info.family_name = "CffHintPreserve"
      ufo.info.postscript_font_name = "CffHintPreserve-Regular"
      ufo.cff_data = {
        global_subrs_bytes: [0].pack("n"),
        private_dict_entries: private_entries,
        local_subrs_bytes: nil,
      }
      chars = [hinted_charstring, plain_charstring, hinted_charstring]
      chars.each_with_index do |bytes, idx|
        name = idx.zero? ? ".notdef" : "g#{idx}"
        glyph = Fontisan::Ufo::Glyph.new(name: name)
        glyph.width = 500
        glyph.add_unicode(0x41 + idx) if idx.positive?
        glyph.cff_charstring = bytes
        ufo.layers.default_layer.add(glyph)
      end
      ufo
    end

    it "keeps raw CharStrings and Private DICT hint data in same-outline OTF compilation" do
      ufo = build_cff_ufo
      path = File.join(tmpdir, "cff-hinted.otf")
      Fontisan::Ufo::Compile::OtfCompiler.new(ufo).compile(output_path: path)
      font = Fontisan::FontLoader.load(path)
      cff = font.table("CFF ")
      raw = cff.charstrings_index(0).to_a
      expect(raw[0]).to eq(hinted_charstring)
      expect(raw[1]).to eq(plain_charstring)
      expect(raw[2]).to eq(hinted_charstring)

      priv = cff.private_dict(0)
      expect(priv.blue_values).to eq([-20, 0, 700, 720])
      expect(priv.std_hw).to eq(80)
      expect(priv.std_vw).to eq(90)
      expect(priv.stem_snap_h).to eq([70, 80])
    end

    it "keeps hintmask/cntrmask bytes and Private DICT hints through subsetting" do
      ufo = build_cff_ufo
      path = File.join(tmpdir, "cff-source.otf")
      Fontisan::Ufo::Compile::OtfCompiler.new(ufo).compile(output_path: path)
      font = Fontisan::FontLoader.load(path)

      builder = Fontisan::Subset::Builder.new(
        font, [0, 1], Fontisan::Subset::Options.new(profile: "pdf")
      )
      subset_path = File.join(tmpdir, "cff-subset.otf")
      File.binwrite(subset_path, builder.build)
      subset_font = Fontisan::FontLoader.load(subset_path)
      sub_cff = subset_font.table("CFF ")

      expect(sub_cff.charstrings_index(0).to_a[0]).to eq(hinted_charstring)
      expect(sub_cff.charstrings_index(0).to_a[1]).to eq(plain_charstring)
      sub_priv = sub_cff.private_dict(0)
      expect(sub_priv.blue_values).to eq([-20, 0, 700, 720])
      expect(sub_priv.other_blues).to eq([-200, -180])
      expect(sub_priv.std_hw).to eq(80)
    end
  end

  describe "instancing outline records" do
    it "round-trips simple glyph instructions through GlyphOutline" do
      instructions = [0xB0, 0x01, 0x21].pack("C*")
      # 1 contour, 2 on-curve points: (0,0), (100,100)
      glyph = [1, 0, 0, 100, 100].pack("s>5") +
        [1].pack("n") +
        [instructions.bytesize].pack("n") + instructions +
        [0x01, 0x01].pack("C*") +
        [0, 100].pack("s>2") + [0, 100].pack("s>2")
      outline = Fontisan::Variation::Instancing::GlyphOutline.parse(glyph)
      expect(outline.instructions).to eq(instructions)
      serialized = outline.serialize(outline.points, [0, 0, 100, 100])
      reparsed = Fontisan::Variation::Instancing::GlyphOutline.parse(serialized)
      expect(reparsed.instructions).to eq(instructions)
    end

    it "preserves composite glyph instruction trailer" do
      instructions = [0xB0, 0x02, 0x20].pack("C*")
      # Composite: 1 component, args (0,0), WE_HAVE_INSTRUCTIONS on last component.
      component = [0x0102, 0].pack("nn") + [0, 0].pack("cc")
      glyph = [-1, 0, 0, 100, 100].pack("s>5") +
        component + [instructions.bytesize].pack("n") + instructions
      outline = Fontisan::Variation::Instancing::GlyphOutline.parse(glyph)
      expect(outline.trailer).to eq(
        [instructions.bytesize].pack("n") + instructions,
      )
      serialized = outline.serialize([[0, 0]], [0, 0, 100, 100])
      reparsed = Fontisan::Variation::Instancing::GlyphOutline.parse(serialized)
      expect(reparsed.trailer).to eq(outline.trailer)
    end
  end
end
