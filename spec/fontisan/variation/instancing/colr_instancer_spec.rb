# frozen_string_literal: true

require "spec_helper"
require "digest"

# COLR v1 instancing: the PaintVar*/VarColorLine/VarAffine2x3/ClipBoxFormat2
# fixture here is the same table the Rust engine's `instance::colr` tests use
# (`crates/fontisan/src/instance/colr.rs`), and the resolved bytes are pinned
# by SHA-256 so the Ruby tier and the engine tiers stay byte-identical.
COLRV1_INSTANCER_HEADER_LEN = 34
# SHA-256 of the resolved fixture at norm [0.5]; the Rust engine's
# `instance::colr` test pins the same digest (byte-identical tiers).
COLRV1_INSTANCER_RESOLVED_SHA256 =
  "e00a89553cca17fad8059328e740c6b7c5a156ac1a8f43aeca0b0bd02360d789"

RSpec.describe Fontisan::Variation::Instancing::ColrInstancer do
  def u16(value) = [value].pack("n")
  def i16(value) = [value].pack("s>")
  def u24(value) = [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF].pack("C3")
  def u32(value) = [value].pack("N")
  def i32(value) = [value].pack("l>")

  def item_variation_store(deltas)
    s = +"".b
    s << u16(1) << u32(12) << u16(1) << u32(22)
    s << u16(1) << u16(1) << i16(0) << i16(16_384) << i16(16_384)
    s << u16(deltas.length) << u16(1) << u16(1) << u16(0)
    deltas.each { |d| s << i16(d) }
    s
  end

  def delta_index_map(length, reverse)
    m = +"".b
    m << [0, 0x05].pack("C2") << u16(length)
    length.times do |i|
      inner = reverse ? length - 1 - i : i
      m << [inner].pack("C")
    end
    m
  end

  def deltas
    d = Array.new(44, 0)
    d[0] = 32
    [1, 2, 3, 4, 5, 6].each_with_index { |v, i| d[1 + i] = v }
    d[7] = 16
    d[8] = 100
    d[9] = -0x2000
    d[10] = -50
    d[20] = 500
    d[24] = 600
    d[25] = -700
    d[30] = 20
    d[40] = -7
    d[41] = -7
    d[42] = 5
    d[43] = 5
    d
  end

  # COLR v1 with glyph 1 PaintVarSolid, glyph 2 PaintVarLinearGradient +
  # VarColorLine, glyph 3 PaintVarTransform, glyph 4 PaintColrLayers (glyph 5
  # PaintGlyph over PaintVarSolid, glyph 6 PaintGlyph over PaintSolid) and a
  # ClipBoxFormat2.
  def var_fixture(with_map: false, with_store: true)
    d = +"".b
    d << ("\x00".b * COLRV1_INSTANCER_HEADER_LEN)

    bgl = d.bytesize
    d << u32(4)
    recs = []
    [1, 2, 3, 4].each do |gid|
      d << u16(gid)
      recs << d.bytesize
      d << u32(0)
    end

    # 1: PaintVarSolid palette 0 alpha 0x2000 varIndexBase 0.
    p1 = d.bytesize
    d << [3].pack("C") << u16(0) << i16(0x2000) << u32(0)
    d[recs[0], 4] = u32(p1 - bgl)

    # 2: PaintVarLinearGradient 10..60, varIndexBase 1, VarColorLine.
    p2 = d.bytesize
    d << [5].pack("C")
    cl_field = d.bytesize
    d << u24(0)
    [10, 20, 30, 40, 50, 60].each { |v| d << i16(v) }
    d << u32(1)
    vcl = d.bytesize
    d << [0].pack("C") << u16(2)
    d << i16(0x1000) << u16(1) << i16(0x4000) << u32(7)
    d << i16(0x2000) << u16(2) << i16(0x2000) << u32(9)
    d[cl_field, 3] = u24(vcl - p2)
    d[recs[1], 4] = u32(p2 - bgl)

    # 3: PaintVarTransform around a PaintSolid; VarAffine2x3 varIndexBase 20.
    p3 = d.bytesize
    d << [13].pack("C")
    pf = d.bytesize
    d << u24(0)
    tf = d.bytesize
    d << u24(0)
    child = d.bytesize
    d << [2].pack("C") << u16(0) << i16(0x4000)
    aff = d.bytesize
    [0x10000, 0, 0, 0x10000, 0, 0].each { |v| d << u32(v) }
    d << u32(20)
    d[pf, 3] = u24(child - p3)
    d[tf, 3] = u24(aff - p3)
    d[recs[2], 4] = u32(p3 - bgl)

    # 4: PaintColrLayers numLayers 2 firstLayerIndex 0.
    p4 = d.bytesize
    d << [1, 2].pack("C2") << u32(0)
    d[recs[3], 4] = u32(p4 - bgl)

    # LayerList: glyph 5 over PaintVarSolid (base 30), glyph 6 over PaintSolid.
    ll = d.bytesize
    d << u32(2)
    l0 = d.bytesize
    d << u32(0)
    l1 = d.bytesize
    d << u32(0)
    lp0 = d.bytesize
    d << [10].pack("C")
    g0 = d.bytesize
    d << u24(0)
    d << u16(5)
    c0 = d.bytesize
    d << [3].pack("C") << u16(0) << i16(0x2000) << u32(30)
    d[g0, 3] = u24(c0 - lp0)
    lp1 = d.bytesize
    d << [10].pack("C")
    g1 = d.bytesize
    d << u24(0)
    d << u16(6)
    c1 = d.bytesize
    d << [2].pack("C") << u16(1) << i16(0x4000)
    d[g1, 3] = u24(c1 - lp1)
    d[l0, 4] = u32(lp0 - ll)
    d[l1, 4] = u32(lp1 - ll)

    # ClipList: glyph range 1..4 -> ClipBoxFormat2 (10,10)-(20,20) base 40.
    cl = d.bytesize
    d << [1].pack("C") << u32(1) << u16(1) << u16(4)
    boxf = d.bytesize
    d << u24(0)
    bx = d.bytesize
    d << [2].pack("C") << i16(10) << i16(10) << i16(20) << i16(20) << u32(40)
    d[boxf, 3] = u24(bx - cl)

    map_at = 0
    if with_map
      map_at = d.bytesize
      d << delta_index_map(deltas.length, true)
    end
    store_at = 0
    if with_store
      store_at = d.bytesize
      d << item_variation_store(deltas)
    end

    d[0, 2] = u16(1)
    d[14, 4] = u32(bgl)
    d[18, 4] = u32(ll)
    d[22, 4] = u32(cl)
    d[26, 4] = u32(map_at)
    d[30, 4] = u32(store_at)
    d
  end

  def resolve(colr_bytes, norm)
    tables = { "COLR" => colr_bytes }
    described_class.new(tables, norm).resolve!
    tables["COLR"]
  end

  def parse(bytes)
    Fontisan::Tables::Colr.read(bytes)
  end

  it "resolves PaintVar solid, gradient and transform paints at half weight" do
    colr = parse(resolve(var_fixture, [0.5]))

    # 1: PaintVarSolid alpha 0x2000 + round(32 * 0.5) = 0x2010.
    paint = colr.paint_for_glyph(1)
    expect(paint).to be_a(Fontisan::Tables::Colr::PaintSolid)
    expect(paint.palette_index).to eq(0)
    expect(paint.alpha_raw).to eq(0x2010)

    # 2: PaintVarLinearGradient fields at 0.5 -> +1,1,2,2,3,3; the color stops
    # resolve and re-order by stop offset; stop 0 alpha clamps to 0x4000.
    paint = colr.paint_for_glyph(2)
    expect(paint).to be_a(Fontisan::Tables::Colr::PaintLinearGradient)
    expect([paint.x0, paint.y0, paint.x1, paint.y1, paint.x2, paint.y2])
      .to eq([11, 21, 32, 42, 53, 63])
    stops = paint.color_line.stops
    expect(stops.map(&:stop_offset_raw)).to eq([0x1000, 0x1008])
    expect(stops.map(&:palette_index)).to eq([2, 1])
    expect(stops.map(&:alpha_raw)).to eq([0x1FE7, 0x4000])
    expect(stops.map(&:var_index_base)).to eq([nil, nil])

    # 3: PaintVarTransform: VarAffine2x3 fields at 0.5 -> xx +250, dx +300,
    # dy -350.
    paint = colr.paint_for_glyph(3)
    expect(paint).to be_a(Fontisan::Tables::Colr::PaintTransform)
    transform = paint.transform
    expect(transform).not_to be_a(Fontisan::Tables::Colr::VarAffine2x3)
    expect([transform.xx_raw, transform.yx_raw, transform.xy_raw,
            transform.yy_raw, transform.dx_raw, transform.dy_raw])
      .to eq([0x10000 + 250, 0, 0, 0x10000, 300, -350])
    expect(paint.paint).to be_a(Fontisan::Tables::Colr::PaintSolid)
    expect(paint.paint.alpha_raw).to eq(0x4000)
  end

  it "rebuilds layers and clip boxes and emits canonical bytes" do
    out = resolve(var_fixture, [0.5])
    colr = parse(out)
    expect(colr.version).to eq(1)
    expect(colr.has_var_index_map?).to be(false)
    expect(colr.has_item_variation_store?).to be(false)
    expect(colr.base_glyph_paint_records.length).to eq(4)

    # 4: PaintColrLayers rebuilt with two layers; layer 0's PaintVarSolid
    # alpha 0x2000 + round(20 * 0.5) = 0x200A.
    paint = colr.paint_for_glyph(4)
    expect(paint).to be_a(Fontisan::Tables::Colr::PaintColrLayers)
    expect([paint.num_layers, paint.first_layer_index]).to eq([2, 0])
    expect(paint.layers.length).to eq(2)
    layer0, layer1 = paint.layers
    expect(layer0).to be_a(Fontisan::Tables::Colr::PaintGlyph)
    expect(layer0.glyph_id).to eq(5)
    expect(layer0.paint.alpha_raw).to eq(0x200A)
    expect(layer1.glyph_id).to eq(6)
    expect(layer1.paint.alpha_raw).to eq(0x4000)

    # ClipBoxFormat2 (10,10)-(20,20) expands outward: floor min, ceil max.
    box = colr.clip_box_for_glyph(2)
    expect(box.format).to eq(1)
    expect(box.bounds).to eq([6, 6, 23, 23])

    # The rewritten table is already canonical: instancing it again is a no-op.
    expect(resolve(out, [0.0])).to eq(out)
    expect(Digest::SHA256.hexdigest(out)).to eq(COLRV1_INSTANCER_RESOLVED_SHA256)
  end

  it "applies a DeltaSetIndexMap and falls back to identity mapping" do
    out = resolve(var_fixture(with_map: true), [0.5])
    # The reversed map points index 0 at item 43 (delta 5): 0x2000 + round(2.5).
    expect(parse(out).paint_for_glyph(1).alpha_raw).to eq(0x2003)

    out = resolve(var_fixture(with_map: false), [0.5])
    expect(parse(out).paint_for_glyph(1).alpha_raw).to eq(0x2010)
  end

  it "resolves var paints to their base values without an ItemVariationStore" do
    out = resolve(var_fixture(with_store: false), [0.5])
    colr = parse(out)
    expect(colr.has_item_variation_store?).to be(false)
    expect(colr.has_var_index_map?).to be(false)
    expect(colr.paint_for_glyph(1).alpha_raw).to eq(0x2000)
    paint = colr.paint_for_glyph(2)
    expect(paint.format).to eq(4)
    expect([paint.x0, paint.y0, paint.x1, paint.y1, paint.x2, paint.y2])
      .to eq([10, 20, 30, 40, 50, 60])
    expect(colr.clip_box_for_glyph(2).bounds).to eq([10, 10, 20, 20])
  end

  def var_solid_table(var_index_base, deltas)
    d = +"".b
    d << ("\x00".b * COLRV1_INSTANCER_HEADER_LEN)
    bgl = d.bytesize
    d << u32(1) << u16(1)
    rec = d.bytesize
    d << u32(0)
    p = d.bytesize
    d << [3].pack("C") << u16(0) << i16(0x2000) << u32(var_index_base)
    d[rec, 4] = u32(p - bgl)
    store_at = d.bytesize
    d << item_variation_store(deltas)
    d[0, 2] = u16(1)
    d[14, 4] = u32(bgl)
    d[30, 4] = u32(store_at)
    d
  end

  it "treats varIndexBase 0xFFFFFFFF as no variation data" do
    out = resolve(var_solid_table(0xFFFF_FFFF, [32]), [1.0])
    expect(parse(out).paint_for_glyph(1).alpha_raw).to eq(0x2000)

    out = resolve(var_solid_table(0, [32]), [1.0])
    expect(parse(out).paint_for_glyph(1).alpha_raw).to eq(0x2020)
  end

  it "leaves COLR v0 tables unchanged" do
    v0 = u16(0) + u16(1) + u32(14) + u32(20) + u16(1) +
      [0, 1, 0, 0, 0, 1].pack("C6") + [0, 5, 0, 3].pack("C4")
    expect(resolve(v0, [0.5])).to eq(v0)
  end

  describe "instancer integration" do
    let(:mono_path) do
      File.expand_path("../../../fixtures/fonts/MonaSansVF/MonaSansMonoVF[wght].ttf", __dir__)
    end

    it "rewrites the COLR v1 table through the TrueType instancer" do
      font = Fontisan::FontLoader.load(mono_path)
      tables = font.table_data.dup
      tables["COLR"] = var_fixture
      out = Fontisan::Variation::Instancing::TrueTypeInstancer.new(
        tables, { "wght" => 700 }
      ).call
      colr = parse(out["COLR"])
      expect(colr.version).to eq(1)
      expect(colr.has_item_variation_store?).to be(false)
      expect(colr.has_var_index_map?).to be(false)
      expect(colr.paint_for_glyph(1)).to be_a(Fontisan::Tables::Colr::PaintSolid)
    end
  end

  describe "tier parity" do
    include TierParity

    let(:mono_path) do
      File.expand_path("../../../fixtures/fonts/MonaSansVF/MonaSansMonoVF[wght].ttf", __dir__)
    end

    def instance_path
      Dir.mktmpdir do |dir|
        font = Fontisan::FontLoader.load(mono_path)
        tables = font.table_data.dup
        tables["COLR"] = var_fixture
        path = File.join(dir, "colr-vf.ttf")
        File.binwrite(path, Fontisan::FontWriter.write_font(tables))
        yield path
      end
    end

    TierParity::TIERS.each do |tier|
      it "instances COLR v1 identically on the #{tier} tier" do
        skip_unless_built(tier)
        instance_path do |path|
          ruby = with_engine("ruby") do
            Fontisan::Reference.instance(path, coords: { "wght" => 700 })
          end
          bytes = with_engine(tier) do
            Fontisan::Reference.instance(path, coords: { "wght" => 700 })
          end
          expect(bytes).to eq(ruby)

          out_path = "#{path}.out.ttf"
          File.binwrite(out_path, bytes)
          colr = parse(Fontisan::FontLoader.load(out_path).table_data["COLR"])
          expect(colr.has_item_variation_store?).to be(false)
          expect(colr.paint_for_glyph(1)).to be_a(Fontisan::Tables::Colr::PaintSolid)
        end
      end
    end
  end

  it "bounds shared paint DAGs by the node budget instead of expanding them" do
    node = [32].pack("C") + u24(8) + [3].pack("C") + u24(8)
    solid = [2].pack("C") + u16(0) + i16(0x4000)
    header = "\x00".b * COLRV1_INSTANCER_HEADER_LEN
    header[0, 2] = u16(1)
    header[14, 4] = u32(34)
    bgl = u32(1) + u16(1) + u32(10)
    colr = header + bgl + (node * 17) + solid
    expect { resolve(colr, [0.5]) }
      .to raise_error(Fontisan::CorruptedTableError, /node budget of 65536/)
  end
end
