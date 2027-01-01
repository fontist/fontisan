# frozen_string_literal: true

require "spec_helper"

ColrV1Fixture = Struct.new(:data, :offsets, keyword_init: true)

RSpec.describe Fontisan::Tables::Colr do
  # ---------------------------------------------------------------------------
  # Binary fixture builders for COLR v1 (and minimal CPAL v1) tables.
  #
  # Every paint builder returns a self-contained paint table: the paint header
  # plus any child paint subtables / color lines / transforms appended after
  # it, with all relative Offset24 values already resolved.
  # ---------------------------------------------------------------------------

  def offset24(value)
    raise "offset24 overflow: #{value}" if value.negative? || value > 0xFFFFFF

    [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF].pack("C3")
  end

  def color_line(stops:, extend_mode: 0, var: false)
    bytes = [extend_mode].pack("C") + [stops.length].pack("n")
    stops.each do |stop|
      fields = [stop[:stop_offset_raw], stop[:palette_index], stop[:alpha_raw]]
      bytes += if var
                 (fields + [stop[:var_index_base]]).pack("s>ns>N")
               else
                 fields.pack("s>ns>")
               end
    end
    bytes
  end

  def paint_solid(palette_index: 0, alpha_raw: 0x4000, var_index_base: nil)
    fmt = var_index_base.nil? ? 2 : 3
    bytes = [fmt].pack("C") + [palette_index].pack("n") +
      [alpha_raw].pack("s>")
    bytes += [var_index_base].pack("N") unless var_index_base.nil?
    bytes
  end

  def paint_linear_gradient(color_line:, x0: 0, y0: 0, x1: 0, y1: 0,
                            x2: 0, y2: 0, var_index_base: nil)
    fmt = var_index_base.nil? ? 4 : 5
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) +
      [x0, y0, x1, y1, x2, y2].pack("s>6") + extra
    header[1, 3] = offset24(header.bytesize)
    header + color_line
  end

  def paint_radial_gradient(color_line:, x0: 0, y0: 0, radius0: 0,
                            x1: 0, y1: 0, radius1: 0, var_index_base: nil)
    fmt = var_index_base.nil? ? 6 : 7
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) +
      [x0, y0].pack("s>2") + [radius0].pack("n") +
      [x1, y1].pack("s>2") + [radius1].pack("n") + extra
    header[1, 3] = offset24(header.bytesize)
    header + color_line
  end

  def paint_sweep_gradient(color_line:, center_x: 0, center_y: 0,
                           start_angle_raw: 0, end_angle_raw: 0,
                           var_index_base: nil)
    fmt = var_index_base.nil? ? 8 : 9
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) +
      [center_x, center_y, start_angle_raw, end_angle_raw].pack("s>4") +
      extra
    header[1, 3] = offset24(header.bytesize)
    header + color_line
  end

  def paint_colr_layers(num_layers:, first_layer_index: 0)
    [1, num_layers].pack("C2") + [first_layer_index].pack("N")
  end

  def paint_glyph(child:, glyph_id:)
    header = [10].pack("C") + offset24(0) + [glyph_id].pack("n")
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_colr_glyph(glyph_id:)
    [11].pack("C") + [glyph_id].pack("n")
  end

  def affine(xx_raw: 0, yx_raw: 0, xy_raw: 0, yy_raw: 0,
             dx_raw: 0, dy_raw: 0, var_index_base: nil)
    bytes = [xx_raw, yx_raw, xy_raw, yy_raw, dx_raw, dy_raw].pack("l>6")
    bytes += [var_index_base].pack("N") unless var_index_base.nil?
    bytes
  end

  def paint_transform(child:, transform:, var: false)
    fmt = var ? 13 : 12
    header = [fmt].pack("C") + offset24(0) + offset24(0)
    transform_offset = header.bytesize + child.bytesize
    header[1, 3] = offset24(header.bytesize)
    header[4, 3] = offset24(transform_offset)
    header + child + transform
  end

  def paint_translate(child:, dx: 0, dy: 0, var_index_base: nil)
    fmt = var_index_base.nil? ? 14 : 15
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) + [dx, dy].pack("s>2") + extra
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_scale(child:, scale_x_raw: 0x4000, scale_y_raw: 0x4000,
                  var_index_base: nil)
    fmt = var_index_base.nil? ? 16 : 17
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) +
      [scale_x_raw, scale_y_raw].pack("s>2") + extra
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_scale_around_center(child:, scale_x_raw:, scale_y_raw:,
                                center_x:, center_y:, var_index_base: nil)
    fmt = var_index_base.nil? ? 18 : 19
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) +
      [scale_x_raw, scale_y_raw, center_x, center_y].pack("s>4") +
      extra
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_scale_uniform(child:, scale_raw:, var_index_base: nil)
    fmt = var_index_base.nil? ? 20 : 21
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) + [scale_raw].pack("s>") + extra
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_scale_uniform_around_center(child:, scale_raw:, center_x:,
                                        center_y:, var_index_base: nil)
    fmt = var_index_base.nil? ? 22 : 23
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) +
      [scale_raw, center_x, center_y].pack("s>3") + extra
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_rotate(child:, angle_raw:, var_index_base: nil)
    fmt = var_index_base.nil? ? 24 : 25
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) + [angle_raw].pack("s>") + extra
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_rotate_around_center(child:, angle_raw:, center_x:, center_y:,
                                 var_index_base: nil)
    fmt = var_index_base.nil? ? 26 : 27
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) +
      [angle_raw, center_x, center_y].pack("s>3") + extra
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_skew(child:, x_skew_angle_raw:, y_skew_angle_raw:,
                 var_index_base: nil)
    fmt = var_index_base.nil? ? 28 : 29
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) +
      [x_skew_angle_raw, y_skew_angle_raw].pack("s>2") + extra
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_skew_around_center(child:, x_skew_angle_raw:, y_skew_angle_raw:,
                               center_x:, center_y:, var_index_base: nil)
    fmt = var_index_base.nil? ? 30 : 31
    extra = var_index_base.nil? ? "".b : [var_index_base].pack("N")
    header = [fmt].pack("C") + offset24(0) +
      [x_skew_angle_raw, y_skew_angle_raw, center_x, center_y].pack("s>4") +
      extra
    header[1, 3] = offset24(header.bytesize)
    header + child
  end

  def paint_composite(source:, backdrop:, composite_mode: 3)
    header = [32].pack("C") + offset24(8) + [composite_mode].pack("C") +
      offset24(8 + source.bytesize)
    header + source + backdrop
  end

  def base_glyph_list(records)
    header_size = 4 + (records.length * 6)
    offsets = []
    cursor = header_size
    records.sort_by(&:first).each do |_glyph_id, paint|
      offsets << cursor
      cursor += paint.bytesize
    end

    bytes = [records.length].pack("N")
    records.sort_by(&:first).each_with_index do |(glyph_id, _paint), i|
      bytes += [glyph_id].pack("n") + [offsets[i]].pack("N")
    end
    bytes + records.sort_by(&:first).map(&:last).join
  end

  def layer_list(paints)
    header_size = 4 + (paints.length * 4)
    offsets = []
    cursor = header_size
    paints.each do |paint|
      offsets << cursor
      cursor += paint.bytesize
    end
    [paints.length].pack("N") + offsets.pack("N*") + paints.join
  end

  def clip_box(format: 1, x_min: 0, y_min: 0, x_max: 0, y_max: 0,
               var_index_base: nil)
    bytes = [format, x_min, y_min, x_max, y_max].pack("Cs>4")
    bytes += [var_index_base].pack("N") if format == 2
    bytes
  end

  def clip_list(clips)
    header_size = 5 + (clips.length * 7)
    offsets = []
    cursor = header_size
    clips.each do |clip|
      offsets << cursor
      cursor += clip[:box].bytesize
    end

    bytes = [1].pack("C") + [clips.length].pack("N")
    clips.each_with_index do |clip, i|
      bytes += [clip[:start], clip[:end]].pack("n2") + offset24(offsets[i])
    end
    bytes + clips.map { |clip| clip[:box] }.join
  end

  def build_colr(glyph_paints: nil, layers: nil, clips: nil,
                 var_index_map: nil, var_store: nil,
                 v0_base_glyphs: [], v0_layers: [])
    header_size = 34
    cursor = header_size
    v0_bytes = "".b

    base_records_offset = 0
    unless v0_base_glyphs.empty?
      base_records_offset = cursor
      v0_base_glyphs.each do |glyph_id, first, count|
        v0_bytes << [glyph_id, first, count].pack("n3")
      end
      cursor += v0_base_glyphs.length * 6
    end

    layer_records_offset = 0
    unless v0_layers.empty?
      layer_records_offset = cursor
      v0_layers.each do |glyph_id, palette|
        v0_bytes << [glyph_id, palette].pack("n2")
      end
      cursor += v0_layers.length * 4
    end

    sections = "".b
    offsets = { base_glyph_records: base_records_offset,
                layer_records: layer_records_offset,
                base_glyph_list: 0, layer_list: 0, clip_list: 0,
                var_index_map: 0, item_variation_store: 0 }

    if glyph_paints
      offsets[:base_glyph_list] = cursor
      bytes = glyph_paints.is_a?(String) ? glyph_paints : base_glyph_list(glyph_paints)
      sections << bytes
      cursor += bytes.bytesize
    end
    offsets[:layer_list], cursor = append_raw(
      sections, cursor, layers,
      layers.is_a?(String) ? nil : method(:layer_list)
    )
    offsets[:clip_list], cursor = append_raw(
      sections, cursor, clips,
      clips.is_a?(String) ? nil : method(:clip_list)
    )
    offsets[:var_index_map], cursor = append_raw(sections, cursor,
                                                 var_index_map, nil)
    offsets[:item_variation_store], _cursor = append_raw(sections, cursor,
                                                         var_store, nil)

    header = [
      1, # version
      v0_base_glyphs.length,
      base_records_offset,
      layer_records_offset,
      v0_layers.length,
      offsets[:base_glyph_list],
      offsets[:layer_list],
      offsets[:clip_list],
      offsets[:var_index_map],
      offsets[:item_variation_store],
    ].pack("nnNNnN5")

    ColrV1Fixture.new(data: header + v0_bytes + sections, offsets: offsets)
  end

  def append_raw(sections, cursor, value, builder)
    return [0, cursor] unless value

    bytes = builder ? builder.call(value) : value
    start = cursor
    sections << bytes
    [start, cursor + bytes.bytesize]
  end

  def build_cpal_v1(colors: [[255, 0, 0, 255]], palette_types: nil,
                    palette_labels: nil, palette_entry_labels: nil)
    num_entries = colors.length
    colors_offset = 26
    cursor = colors_offset + (colors.length * 4)

    types_offset = 0
    types_bytes = "".b
    if palette_types
      types_offset = cursor
      types_bytes = palette_types.pack("N*")
      cursor += types_bytes.bytesize
    end

    labels_offset = 0
    labels_bytes = "".b
    if palette_labels
      labels_offset = cursor
      labels_bytes = palette_labels.pack("n*")
      cursor += labels_bytes.bytesize
    end

    entry_labels_offset = 0
    entry_labels_bytes = "".b
    if palette_entry_labels
      entry_labels_offset = cursor
      entry_labels_bytes = palette_entry_labels.pack("n*")
    end

    header = [1, num_entries, 1, colors.length, colors_offset].pack("nnnnN")
    indices = [0].pack("n")
    v1_offsets = [types_offset, labels_offset, entry_labels_offset].pack("N3")
    color_bytes = colors.flatten.pack("C*")

    header + indices + v1_offsets + color_bytes + types_bytes + labels_bytes +
      entry_labels_bytes
  end

  def parse_v1(data)
    Fontisan::Tables::Colr.read(data)
  end

  def single_paint(paint_bytes, **colr_options)
    fixture = build_colr(glyph_paints: [[42, paint_bytes]], **colr_options)
    parse_v1(fixture.data).paint_for_glyph(42)
  end

  describe "COLR v1 header and lists" do
    let(:solid_paints) do
      [
        [10, paint_solid(palette_index: 3, alpha_raw: 8192)],
        [20, paint_solid(palette_index: 1, alpha_raw: 0x4000)],
      ]
    end

    let(:fixture) do
      build_colr(
        glyph_paints: solid_paints,
        layers: [paint_solid(palette_index: 0)],
        var_index_map: [0, 0, 0, 0].pack("C*"),
        var_store: [0, 0, 0, 0, 0, 0, 0, 0].pack("C*"),
      )
    end

    let(:colr) { parse_v1(fixture.data) }

    it "parses the v1 header and is valid" do
      expect(colr.version).to eq(1)
      expect(colr.valid?).to be true
      expect(colr.num_base_glyph_records).to eq(0)
      expect(colr.num_layer_records).to eq(0)
      expect(colr.base_glyph_records).to eq([])
      expect(colr.layer_records).to eq([])
    end

    it "exposes the v1 list offsets from the header" do
      expect(colr.base_glyph_list_offset).to eq(fixture.offsets[:base_glyph_list])
      expect(colr.layer_list_offset).to eq(fixture.offsets[:layer_list])
      expect(colr.clip_list_offset).to eq(0)
      expect(colr.var_index_map_offset).to eq(fixture.offsets[:var_index_map])
      expect(colr.item_variation_store_offset).to eq(fixture.offsets[:item_variation_store])
      expect(colr.has_var_index_map?).to be true
      expect(colr.has_item_variation_store?).to be true
      expect(colr.clip_list).to be_nil
    end

    it "parses BaseGlyphPaintRecords with glyph IDs and relative paint offsets" do
      records = colr.base_glyph_paint_records
      expect(records.length).to eq(2)
      expect(records[0]).to be_a(described_class::BaseGlyphPaintRecord)
      expect(records[0].glyph_id).to eq(10)
      expect(records[0].paint_offset).to eq(4 + (2 * 6))
      expect(records[1].glyph_id).to eq(20)
      expect(records[1].paint_offset).to be > records[0].paint_offset
      expect(colr.base_glyph_paint_record(10)).to equal(records[0])
      expect(colr.base_glyph_paint_record(99)).to be_nil
    end

    it "parses LayerList paint offsets" do
      expect(colr.layer_list_offsets.length).to eq(1)
      expect(colr.layer_list_offsets[0]).to eq(4 + 4)
    end

    it "resolves the root paint at the BaseGlyphList-relative offset" do
      paint = colr.paint_for_glyph(10)
      record = colr.base_glyph_paint_record(10)
      expect(paint).to be_a(described_class::PaintSolid)
      expect(paint.palette_index).to eq(3)
      expect(paint.offset).to eq(colr.base_glyph_list_offset + record.paint_offset)
    end

    it "answers color glyph queries from v1 records" do
      expect(colr.has_color_glyph?(10)).to be true
      expect(colr.has_color?(20)).to be true
      expect(colr.has_color_glyph?(99)).to be false
      expect(colr.color_glyph_ids).to eq([10, 20])
      expect(colr.num_color_glyphs).to eq(2)
      expect(colr.layers_for_glyph(10)).to eq([])
      expect(colr.paint_for_glyph(99)).to be_nil
    end

    it "rejects v0-only lookups on a v1 table" do
      expect(colr.paint_for_glyph(10)).not_to be_nil
      expect(colr.base_glyph_records).to be_empty
      expect(colr.layers_for_glyph(10)).to eq([])
    end

    it "handles absent optional v1 lists" do
      minimal = build_colr(glyph_paints: [[10, paint_solid]])
      colr = parse_v1(minimal.data)

      expect(colr.version).to eq(1)
      expect(colr.layer_list_offset).to eq(0)
      expect(colr.clip_list_offset).to eq(0)
      expect(colr.var_index_map_offset).to eq(0)
      expect(colr.item_variation_store_offset).to eq(0)
      expect(colr.layer_list_offsets).to eq([])
      expect(colr.clip_list).to be_nil
      expect(colr.has_var_index_map?).to be false
      expect(colr.has_item_variation_store?).to be false
      expect(colr.valid?).to be true
    end

    it "handles an empty BaseGlyphList" do
      empty = build_colr(glyph_paints: [])
      colr = parse_v1(empty.data)

      expect(colr.version).to eq(1)
      expect(colr.base_glyph_paint_records).to eq([])
      expect(colr.color_glyph_ids).to eq([])
      expect(colr.num_color_glyphs).to eq(0)
      expect(colr.valid?).to be true
    end

    it "keeps v0 records working alongside v1 paint records" do
      mixed = build_colr(
        glyph_paints: [[10, paint_solid(palette_index: 1)]],
        v0_base_glyphs: [[5, 0, 1]],
        v0_layers: [[100, 2]],
      )
      colr = parse_v1(mixed.data)

      expect(colr.version).to eq(1)
      expect(colr.num_base_glyph_records).to eq(1)
      expect(colr.layers_for_glyph(5).map(&:glyph_id)).to eq([100])
      expect(colr.layers_for_glyph(5).map(&:palette_index)).to eq([2])
      expect(colr.has_color_glyph?(5)).to be true
      expect(colr.paint_for_glyph(10)).to be_a(described_class::PaintSolid)
      expect(colr.color_glyph_ids).to eq([5, 10])
      expect(colr.num_color_glyphs).to eq(2)
      expect(colr.valid?).to be true
    end
  end

  describe "Paint formats" do
    it "parses PaintColrLayers (format 1) with resolved LayerList paints" do
      fixture = build_colr(
        glyph_paints: [[10, paint_colr_layers(num_layers: 2, first_layer_index: 0)]],
        layers: [
          paint_solid(palette_index: 1, alpha_raw: 8192),
          paint_solid(palette_index: 2, alpha_raw: 16_384),
        ],
      )
      colr = parse_v1(fixture.data)
      node = colr.paint_for_glyph(10)

      expect(node).to be_a(described_class::PaintColrLayers)
      expect(node.format).to eq(1)
      expect(node.format_name).to eq(:paint_colr_layers)
      expect(node.num_layers).to eq(2)
      expect(node.first_layer_index).to eq(0)
      expect(node.layers.length).to eq(2)
      expect(node.layers[0]).to be_a(described_class::PaintSolid)
      expect(node.layers[0].palette_index).to eq(1)
      expect(node.layers[1].palette_index).to eq(2)
      expect(node.layers[1].alpha).to eq(1.0)
      expect(node.layers[0].offset).to eq(colr.layer_list_offset + colr.layer_list_offsets[0])
      expect(node.children).to equal(node.layers)
      expect(node.variable?).to be false
    end

    it "supports a non-zero firstLayerIndex in PaintColrLayers" do
      fixture = build_colr(
        glyph_paints: [[10, paint_colr_layers(num_layers: 1, first_layer_index: 1)]],
        layers: [
          paint_solid(palette_index: 1),
          paint_solid(palette_index: 2),
        ],
      )
      node = parse_v1(fixture.data).paint_for_glyph(10)

      expect(node.first_layer_index).to eq(1)
      expect(node.layers.length).to eq(1)
      expect(node.layers[0].palette_index).to eq(2)
    end

    it "parses PaintSolid (format 2)" do
      node = single_paint(paint_solid(palette_index: 5, alpha_raw: 8192))

      expect(node).to be_a(described_class::PaintSolid)
      expect(node.format).to eq(2)
      expect(node.format_name).to eq(:paint_solid)
      expect(node.palette_index).to eq(5)
      expect(node.alpha_raw).to eq(8192)
      expect(node.alpha).to eq(0.5)
      expect(node.var_index_base).to be_nil
      expect(node.variable?).to be false
      expect(node.children).to eq([])
    end

    it "parses PaintVarSolid (format 3)" do
      node = single_paint(
        paint_solid(palette_index: 0xFFFF, alpha_raw: -8192, var_index_base: 12),
      )

      expect(node).to be_a(described_class::PaintSolid)
      expect(node.format).to eq(3)
      expect(node.format_name).to eq(:paint_var_solid)
      expect(node.palette_index).to eq(0xFFFF)
      expect(node.alpha).to eq(-0.5)
      expect(node.var_index_base).to eq(12)
      expect(node.variable?).to be true
    end

    it "parses PaintLinearGradient (format 4)" do
      line = color_line(
        extend_mode: 1,
        stops: [
          { stop_offset_raw: 0, palette_index: 0, alpha_raw: 16_384 },
          { stop_offset_raw: 8192, palette_index: 2, alpha_raw: 8192 },
        ],
      )
      node = single_paint(
        paint_linear_gradient(color_line: line, x0: 10, y0: 20, x1: 30,
                              y1: 40, x2: 50, y2: 60),
      )

      expect(node).to be_a(described_class::PaintLinearGradient)
      expect(node.format).to eq(4)
      expect(node.format_name).to eq(:paint_linear_gradient)
      expect(node.x0).to eq(10)
      expect(node.y0).to eq(20)
      expect(node.x1).to eq(30)
      expect(node.y1).to eq(40)
      expect(node.x2).to eq(50)
      expect(node.y2).to eq(60)
      expect(node.variable?).to be false
      expect(node.color_line).to be_a(described_class::ColorLine)
      expect(node.color_line.variable?).to be false
      expect(node.color_line.extend_mode).to eq(1)
      expect(node.color_line.extend_mode_name).to eq(:repeat)
      expect(node.color_line.stops.length).to eq(2)
      expect(node.color_line.stops[1].stop_offset).to eq(0.5)
      expect(node.color_line.stops[1].palette_index).to eq(2)
      expect(node.color_line.stops[1].alpha).to eq(0.5)
      expect(node.color_line.stops[0].variable?).to be false
    end

    it "parses PaintVarLinearGradient (format 5) with VarColorLine" do
      line = color_line(
        extend_mode: 2,
        var: true,
        stops: [
          { stop_offset_raw: -8192, palette_index: 3, alpha_raw: 4096,
            var_index_base: 21 },
        ],
      )
      node = single_paint(
        paint_linear_gradient(color_line: line, x0: 1, y0: 2, x1: 3,
                              y1: 4, x2: 5, y2: 6, var_index_base: 7),
      )

      expect(node).to be_a(described_class::PaintLinearGradient)
      expect(node.format).to eq(5)
      expect(node.format_name).to eq(:paint_var_linear_gradient)
      expect(node.var_index_base).to eq(7)
      expect(node.variable?).to be true
      expect(node.color_line).to be_a(described_class::VarColorLine)
      expect(node.color_line.variable?).to be true
      expect(node.color_line.extend_mode_name).to eq(:reflect)
      stop = node.color_line.stops[0]
      expect(stop).to be_a(described_class::VarColorStop)
      expect(stop.stop_offset).to eq(-0.5)
      expect(stop.palette_index).to eq(3)
      expect(stop.alpha).to eq(0.25)
      expect(stop.var_index_base).to eq(21)
      expect(stop.variable?).to be true
    end

    it "parses PaintRadialGradient (format 6)" do
      line = color_line(stops: [{ stop_offset_raw: 0, palette_index: 1,
                                  alpha_raw: 16_384 }])
      node = single_paint(
        paint_radial_gradient(color_line: line, x0: -10, y0: 20,
                              radius0: 100, x1: 30, y1: -40, radius1: 250),
      )

      expect(node).to be_a(described_class::PaintRadialGradient)
      expect(node.format).to eq(6)
      expect(node.format_name).to eq(:paint_radial_gradient)
      expect(node.x0).to eq(-10)
      expect(node.y0).to eq(20)
      expect(node.radius0).to eq(100)
      expect(node.x1).to eq(30)
      expect(node.y1).to eq(-40)
      expect(node.radius1).to eq(250)
      expect(node.variable?).to be false
      expect(node.color_line).to be_a(described_class::ColorLine)
    end

    it "parses PaintVarRadialGradient (format 7)" do
      line = color_line(var: true, stops: [{ stop_offset_raw: 8192,
                                             palette_index: 4,
                                             alpha_raw: 8192,
                                             var_index_base: 5 }])
      node = single_paint(
        paint_radial_gradient(color_line: line, x0: 1, y0: 2, radius0: 3,
                              x1: 4, y1: 5, radius1: 6, var_index_base: 33),
      )

      expect(node).to be_a(described_class::PaintRadialGradient)
      expect(node.format).to eq(7)
      expect(node.format_name).to eq(:paint_var_radial_gradient)
      expect(node.var_index_base).to eq(33)
      expect(node.variable?).to be true
      expect(node.color_line).to be_a(described_class::VarColorLine)
      expect(node.color_line.stops[0]).to be_a(described_class::VarColorStop)
    end

    it "parses PaintSweepGradient (format 8) with biased angles" do
      line = color_line(stops: [{ stop_offset_raw: 0, palette_index: 1,
                                  alpha_raw: 16_384 }])
      node = single_paint(
        paint_sweep_gradient(color_line: line, center_x: -50, center_y: 75,
                             start_angle_raw: -16_384, end_angle_raw: 8192),
      )

      expect(node).to be_a(described_class::PaintSweepGradient)
      expect(node.format).to eq(8)
      expect(node.format_name).to eq(:paint_sweep_gradient)
      expect(node.center_x).to eq(-50)
      expect(node.center_y).to eq(75)
      expect(node.start_angle_raw).to eq(-16_384)
      expect(node.end_angle_raw).to eq(8192)
      expect(node.start_angle).to eq(0.0)
      expect(node.end_angle).to eq(270.0)
      expect(node.variable?).to be false
    end

    it "parses PaintVarSweepGradient (format 9)" do
      line = color_line(var: true, stops: [{ stop_offset_raw: 0,
                                             palette_index: 1,
                                             alpha_raw: 16_384,
                                             var_index_base: 2 }])
      node = single_paint(
        paint_sweep_gradient(color_line: line, center_x: 1, center_y: 2,
                             start_angle_raw: 0, end_angle_raw: 8192,
                             var_index_base: 44),
      )

      expect(node).to be_a(described_class::PaintSweepGradient)
      expect(node.format).to eq(9)
      expect(node.format_name).to eq(:paint_var_sweep_gradient)
      expect(node.var_index_base).to eq(44)
      expect(node.variable?).to be true
      expect(node.color_line).to be_a(described_class::VarColorLine)
      expect(node.start_angle).to eq(180.0)
    end

    it "parses PaintGlyph (format 10)" do
      node = single_paint(
        paint_glyph(child: paint_solid(palette_index: 4, alpha_raw: 16_384),
                    glyph_id: 55),
      )

      expect(node).to be_a(described_class::PaintGlyph)
      expect(node.format).to eq(10)
      expect(node.format_name).to eq(:paint_glyph)
      expect(node.glyph_id).to eq(55)
      expect(node.paint).to be_a(described_class::PaintSolid)
      expect(node.paint.palette_index).to eq(4)
      expect(node.children).to eq([node.paint])
      expect(node.variable?).to be false
    end

    it "parses PaintColrGlyph (format 11) and resolves the target glyph" do
      fixture = build_colr(
        glyph_paints: [
          [10, paint_colr_glyph(glyph_id: 20)],
          [20, paint_solid(palette_index: 7, alpha_raw: 8192)],
        ],
      )
      colr = parse_v1(fixture.data)
      node = colr.paint_for_glyph(10)

      expect(node).to be_a(described_class::PaintColrGlyph)
      expect(node.format).to eq(11)
      expect(node.format_name).to eq(:paint_colr_glyph)
      expect(node.glyph_id).to eq(20)
      expect(node.paint).to be_a(described_class::PaintSolid)
      expect(node.paint.palette_index).to eq(7)
      expect(node.paint).to equal(colr.paint_for_glyph(20))
      expect(node.children).to eq([node.paint])
    end

    it "leaves PaintColrGlyph paint nil when the target glyph is absent" do
      node = single_paint(paint_colr_glyph(glyph_id: 99))

      expect(node).to be_a(described_class::PaintColrGlyph)
      expect(node.glyph_id).to eq(99)
      expect(node.paint).to be_nil
      expect(node.children).to eq([])
    end

    it "parses PaintTransform (format 12) with Affine2x3" do
      transform = affine(
        xx_raw: 98_304, yx_raw: 0, xy_raw: -65_536, yy_raw: 65_536,
        dx_raw: 655_360, dy_raw: -327_680
      )
      node = single_paint(
        paint_transform(child: paint_solid(palette_index: 0),
                        transform: transform),
      )

      expect(node).to be_a(described_class::PaintTransform)
      expect(node.format).to eq(12)
      expect(node.format_name).to eq(:paint_transform)
      expect(node.variable?).to be false
      expect(node.var_index_base).to be_nil
      expect(node.paint).to be_a(described_class::PaintSolid)
      expect(node.transform).to be_a(described_class::Affine2x3)
      expect(node.transform).not_to be_a(described_class::VarAffine2x3)
      expect(node.transform.xx).to eq(1.5)
      expect(node.transform.yx).to eq(0.0)
      expect(node.transform.xy).to eq(-1.0)
      expect(node.transform.yy).to eq(1.0)
      expect(node.transform.dx).to eq(10.0)
      expect(node.transform.dy).to eq(-5.0)
      expect(node.transform.variable?).to be false
      expect(node.children).to eq([node.paint])
    end

    it "parses PaintVarTransform (format 13) with VarAffine2x3" do
      transform = affine(
        xx_raw: 65_536, yy_raw: 65_536, dx_raw: 131_072,
        var_index_base: 9
      )
      node = single_paint(
        paint_transform(child: paint_solid(palette_index: 0),
                        transform: transform, var: true),
      )

      expect(node).to be_a(described_class::PaintTransform)
      expect(node.format).to eq(13)
      expect(node.format_name).to eq(:paint_var_transform)
      expect(node.transform).to be_a(described_class::VarAffine2x3)
      expect(node.transform.variable?).to be true
      expect(node.transform.var_index_base).to eq(9)
      expect(node.transform.dx).to eq(2.0)
      expect(node.var_index_base).to eq(9)
      expect(node.variable?).to be true
    end

    it "parses PaintTranslate (format 14) and PaintVarTranslate (format 15)" do
      plain = single_paint(
        paint_translate(child: paint_solid(palette_index: 1), dx: 100, dy: -40),
      )
      var = single_paint(
        paint_translate(child: paint_solid(palette_index: 2), dx: 7, dy: 8,
                        var_index_base: 5),
      )

      expect(plain.format).to eq(14)
      expect(plain.format_name).to eq(:paint_translate)
      expect(plain.dx).to eq(100)
      expect(plain.dy).to eq(-40)
      expect(plain.variable?).to be false
      expect(plain.paint.palette_index).to eq(1)
      expect(var.format).to eq(15)
      expect(var.format_name).to eq(:paint_var_translate)
      expect(var.var_index_base).to eq(5)
      expect(var.variable?).to be true
      expect(var.dx).to eq(7)
    end

    it "parses PaintScale (format 16) and PaintVarScale (format 17)" do
      plain = single_paint(
        paint_scale(child: paint_solid, scale_x_raw: 8192, scale_y_raw: 16_384),
      )
      var = single_paint(
        paint_scale(child: paint_solid, scale_x_raw: 8192, scale_y_raw: -8192,
                    var_index_base: 11),
      )

      expect(plain.format).to eq(16)
      expect(plain.format_name).to eq(:paint_scale)
      expect(plain.scale_x).to eq(0.5)
      expect(plain.scale_y).to eq(1.0)
      expect(plain.variable?).to be false
      expect(plain.children).to eq([plain.paint])
      expect(var.format).to eq(17)
      expect(var.format_name).to eq(:paint_var_scale)
      expect(var.var_index_base).to eq(11)
      expect(var.scale_y).to eq(-0.5)
      expect(var.variable?).to be true
    end

    it "parses PaintScaleAroundCenter (format 18) and var (format 19)" do
      plain = single_paint(
        paint_scale_around_center(child: paint_solid, scale_x_raw: 8192,
                                  scale_y_raw: -8192, center_x: 25,
                                  center_y: -10),
      )
      var = single_paint(
        paint_scale_around_center(child: paint_solid, scale_x_raw: 8192,
                                  scale_y_raw: 8192, center_x: 1, center_y: 2,
                                  var_index_base: 6),
      )

      expect(plain.format).to eq(18)
      expect(plain.format_name).to eq(:paint_scale_around_center)
      expect(plain.scale_x).to eq(0.5)
      expect(plain.scale_y).to eq(-0.5)
      expect(plain.center_x).to eq(25)
      expect(plain.center_y).to eq(-10)
      expect(plain.variable?).to be false
      expect(var.format).to eq(19)
      expect(var.format_name).to eq(:paint_var_scale_around_center)
      expect(var.var_index_base).to eq(6)
      expect(var.variable?).to be true
    end

    it "parses PaintScaleUniform (format 20) and var (format 21)" do
      plain = single_paint(
        paint_scale_uniform(child: paint_solid, scale_raw: 12_288),
      )
      var = single_paint(
        paint_scale_uniform(child: paint_solid, scale_raw: 12_288,
                            var_index_base: 8),
      )

      expect(plain.format).to eq(20)
      expect(plain.format_name).to eq(:paint_scale_uniform)
      expect(plain.scale).to eq(0.75)
      expect(plain.variable?).to be false
      expect(var.format).to eq(21)
      expect(var.format_name).to eq(:paint_var_scale_uniform)
      expect(var.scale).to eq(0.75)
      expect(var.var_index_base).to eq(8)
      expect(var.variable?).to be true
    end

    it "parses PaintScaleUniformAroundCenter (format 22) and var (format 23)" do
      plain = single_paint(
        paint_scale_uniform_around_center(child: paint_solid,
                                          scale_raw: 24_576, center_x: 10,
                                          center_y: -20),
      )
      var = single_paint(
        paint_scale_uniform_around_center(child: paint_solid,
                                          scale_raw: 16_384, center_x: 3,
                                          center_y: 4, var_index_base: 14),
      )

      expect(plain.format).to eq(22)
      expect(plain.format_name).to eq(:paint_scale_uniform_around_center)
      expect(plain.scale).to eq(1.5)
      expect(plain.center_x).to eq(10)
      expect(plain.center_y).to eq(-20)
      expect(plain.variable?).to be false
      expect(var.format).to eq(23)
      expect(var.format_name).to eq(:paint_var_scale_uniform_around_center)
      expect(var.center_x).to eq(3)
      expect(var.var_index_base).to eq(14)
    end

    it "parses PaintRotate (format 24) and var (format 25)" do
      plain = single_paint(
        paint_rotate(child: paint_solid, angle_raw: 8192),
      )
      var = single_paint(
        paint_rotate(child: paint_solid, angle_raw: -8192, var_index_base: 18),
      )

      expect(plain.format).to eq(24)
      expect(plain.format_name).to eq(:paint_rotate)
      expect(plain.angle).to eq(90.0)
      expect(plain.angle_raw).to eq(8192)
      expect(plain.variable?).to be false
      expect(var.format).to eq(25)
      expect(var.format_name).to eq(:paint_var_rotate)
      expect(var.angle).to eq(-90.0)
      expect(var.var_index_base).to eq(18)
    end

    it "parses PaintRotateAroundCenter (format 26) and var (format 27)" do
      plain = single_paint(
        paint_rotate_around_center(child: paint_solid, angle_raw: 8192,
                                   center_x: 5, center_y: 15),
      )
      var = single_paint(
        paint_rotate_around_center(child: paint_solid, angle_raw: 4096,
                                   center_x: -5, center_y: 6,
                                   var_index_base: 22),
      )

      expect(plain.format).to eq(26)
      expect(plain.format_name).to eq(:paint_rotate_around_center)
      expect(plain.angle).to eq(90.0)
      expect(plain.center_x).to eq(5)
      expect(plain.center_y).to eq(15)
      expect(plain.variable?).to be false
      expect(var.format).to eq(27)
      expect(var.format_name).to eq(:paint_var_rotate_around_center)
      expect(var.angle).to eq(45.0)
      expect(var.center_x).to eq(-5)
      expect(var.var_index_base).to eq(22)
    end

    it "parses PaintSkew (format 28) and var (format 29)" do
      plain = single_paint(
        paint_skew(child: paint_solid, x_skew_angle_raw: 4096,
                   y_skew_angle_raw: -4096),
      )
      var = single_paint(
        paint_skew(child: paint_solid, x_skew_angle_raw: 4096,
                   y_skew_angle_raw: 4096, var_index_base: 26),
      )

      expect(plain.format).to eq(28)
      expect(plain.format_name).to eq(:paint_skew)
      expect(plain.x_skew_angle).to eq(45.0)
      expect(plain.y_skew_angle).to eq(-45.0)
      expect(plain.variable?).to be false
      expect(var.format).to eq(29)
      expect(var.format_name).to eq(:paint_var_skew)
      expect(var.x_skew_angle).to eq(45.0)
      expect(var.var_index_base).to eq(26)
      expect(var.variable?).to be true
    end

    it "parses PaintSkewAroundCenter (format 30) and var (format 31)" do
      plain = single_paint(
        paint_skew_around_center(child: paint_solid, x_skew_angle_raw: 4096,
                                 y_skew_angle_raw: -4096, center_x: 3,
                                 center_y: -7),
      )
      var = single_paint(
        paint_skew_around_center(child: paint_solid, x_skew_angle_raw: 8192,
                                 y_skew_angle_raw: 0, center_x: 1, center_y: 2,
                                 var_index_base: 30),
      )

      expect(plain.format).to eq(30)
      expect(plain.format_name).to eq(:paint_skew_around_center)
      expect(plain.x_skew_angle).to eq(45.0)
      expect(plain.y_skew_angle).to eq(-45.0)
      expect(plain.center_x).to eq(3)
      expect(plain.center_y).to eq(-7)
      expect(plain.variable?).to be false
      expect(var.format).to eq(31)
      expect(var.format_name).to eq(:paint_var_skew_around_center)
      expect(var.x_skew_angle).to eq(90.0)
      expect(var.center_x).to eq(1)
      expect(var.var_index_base).to eq(30)
    end

    it "parses PaintComposite (format 32) with source, mode and backdrop" do
      source = paint_glyph(child: paint_solid(palette_index: 1), glyph_id: 60)
      backdrop = paint_solid(palette_index: 2, alpha_raw: 8192)
      node = single_paint(
        paint_composite(source: source, backdrop: backdrop,
                        composite_mode: 23),
      )

      expect(node).to be_a(described_class::PaintComposite)
      expect(node.format).to eq(32)
      expect(node.format_name).to eq(:paint_composite)
      expect(node.composite_mode).to eq(23)
      expect(node.composite_mode_name).to eq(:multiply)
      expect(node.source_paint).to be_a(described_class::PaintGlyph)
      expect(node.source_paint.glyph_id).to eq(60)
      expect(node.source_paint.paint.palette_index).to eq(1)
      expect(node.backdrop_paint).to be_a(described_class::PaintSolid)
      expect(node.backdrop_paint.palette_index).to eq(2)
      expect(node.source).to equal(node.source_paint)
      expect(node.backdrop).to equal(node.backdrop_paint)
      expect(node.children).to eq([node.source_paint, node.backdrop_paint])
      expect(node.variable?).to be false
    end

    it "resolves nested transforms, gradients, layers and composites" do
      gradient = paint_linear_gradient(
        color_line: color_line(stops: [{ stop_offset_raw: 0,
                                         palette_index: 0,
                                         alpha_raw: 16_384 }]),
        x0: 0, y0: 0, x1: 100, y1: 0, x2: 0, y2: 100
      )
      source = paint_transform(
        child: paint_glyph(child: gradient, glyph_id: 77),
        transform: affine(xx_raw: 65_536, yy_raw: 65_536, dx_raw: 131_072),
      )
      backdrop = paint_colr_layers(num_layers: 1, first_layer_index: 0)
      root = paint_composite(source: source, backdrop: backdrop,
                             composite_mode: 3)
      fixture = build_colr(
        glyph_paints: [[42, root]],
        layers: [paint_solid(palette_index: 9)],
      )
      node = parse_v1(fixture.data).paint_for_glyph(42)

      expect(node).to be_a(described_class::PaintComposite)
      expect(node.composite_mode_name).to eq(:src_over)
      expect(node.source_paint).to be_a(described_class::PaintTransform)
      expect(node.source_paint.transform.dx).to eq(2.0)
      glyph = node.source_paint.paint
      expect(glyph).to be_a(described_class::PaintGlyph)
      expect(glyph.glyph_id).to eq(77)
      expect(glyph.paint).to be_a(described_class::PaintLinearGradient)
      expect(glyph.paint.x1).to eq(100)
      expect(node.backdrop_paint).to be_a(described_class::PaintColrLayers)
      layer = node.backdrop_paint.layers[0]
      expect(layer).to be_a(described_class::PaintSolid)
      expect(layer.palette_index).to eq(9)
      expect(node.children).to eq([node.source_paint, node.backdrop_paint])
    end
  end

  describe "ClipList and ClipBox" do
    let(:format1_box) do
      clip_box(format: 1, x_min: -100, y_min: -50, x_max: 300, y_max: 400)
    end

    let(:format2_box) do
      clip_box(format: 2, x_min: -5, y_min: -6, x_max: 7, y_max: 8,
               var_index_base: 9)
    end

    let(:fixture) do
      build_colr(
        glyph_paints: [[10, paint_solid]],
        clips: [
          { start: 10, end: 20, box: format1_box },
          { start: 30, end: 40, box: format2_box },
        ],
      )
    end

    let(:colr) { parse_v1(fixture.data) }

    it "parses the ClipList header and ClipRecords" do
      list = colr.clip_list

      expect(colr.clip_list_offset).to eq(fixture.offsets[:clip_list])
      expect(list).to be_a(described_class::ClipList)
      expect(list.format).to eq(1)
      expect(list.clips.length).to eq(2)
      expect(list.records.length).to eq(2)
      expect(list.clips[0]).to be_a(described_class::ClipRecord)
      expect(list.clips[0].start_glyph_id).to eq(10)
      expect(list.clips[0].end_glyph_id).to eq(20)
      expect(list.clips[0].clip_box_offset).to eq(5 + (2 * 7))
      expect(list.clips[1].start_glyph_id).to eq(30)
      expect(list.clips[1].end_glyph_id).to eq(40)
      expect(list.clips[1].clip_box_offset).to eq(5 + (2 * 7) + format1_box.bytesize)
    end

    it "parses ClipBox format 1" do
      box = colr.clip_list.clips[0].clip_box

      expect(box).to be_a(described_class::ClipBox)
      expect(box.format).to eq(1)
      expect(box.x_min).to eq(-100)
      expect(box.y_min).to eq(-50)
      expect(box.x_max).to eq(300)
      expect(box.y_max).to eq(400)
      expect(box.bounds).to eq([-100, -50, 300, 400])
      expect(box.var_index_base).to be_nil
      expect(box.variable?).to be false
    end

    it "parses ClipBox format 2 with a variation index base" do
      box = colr.clip_list.clips[1].clip_box

      expect(box.format).to eq(2)
      expect(box.bounds).to eq([-5, -6, 7, 8])
      expect(box.var_index_base).to eq(9)
      expect(box.variable?).to be true
    end

    it "looks up clip records and boxes by glyph ID" do
      expect(colr.clip_list.clip_record_for_glyph(10).start_glyph_id).to eq(10)
      expect(colr.clip_list.clip_record_for_glyph(20).end_glyph_id).to eq(20)
      expect(colr.clip_list.clip_record_for_glyph(21)).to be_nil
      expect(colr.clip_box_for_glyph(15).bounds).to eq([-100, -50, 300, 400])
      expect(colr.clip_box_for_glyph(25)).to be_nil
      second = colr.clip_box_for_glyph(35)
      expect(second.format).to eq(2)
      expect(second.var_index_base).to eq(9)
      expect(colr.clip_box_for_glyph(99)).to be_nil
    end

    it "handles an empty ClipList" do
      empty = build_colr(glyph_paints: [[10, paint_solid]], clips: [])
      colr = parse_v1(empty.data)

      expect(colr.clip_list).to be_a(described_class::ClipList)
      expect(colr.clip_list.clips).to eq([])
      expect(colr.clip_box_for_glyph(10)).to be_nil
    end
  end

  describe "malformed and hostile COLR v1 tables" do
    def expect_corrupt(data, pattern)
      expect { parse_v1(data) }.to raise_error(
        Fontisan::CorruptedTableError,
        /\AFailed to parse COLR table: .*#{pattern}/,
      )
    end

    it "raises on cyclic PaintColrGlyph references" do
      fixture = build_colr(
        glyph_paints: [
          [10, paint_colr_glyph(glyph_id: 20)],
          [20, paint_colr_glyph(glyph_id: 10)],
        ],
      )

      expect_corrupt(fixture.data, "Cyclic paint graph reference")
    end

    it "raises on self-referential PaintColrLayers layers" do
      layers = [paint_colr_layers(num_layers: 1, first_layer_index: 0)]
      fixture = build_colr(
        glyph_paints: [[10, paint_colr_layers(num_layers: 1, first_layer_index: 0)]],
        layers: layers,
      )

      expect_corrupt(fixture.data, "Cyclic paint graph reference")
    end

    it "raises when paint graph depth exceeds the budget" do
      paint = paint_solid
      70.times { paint = paint_translate(child: paint, dx: 1, dy: 1) }

      expect_corrupt(build_colr(glyph_paints: [[10, paint]]).data,
                     "maximum depth")
    end

    it "raises on unsupported paint format" do
      expect_corrupt(build_colr(glyph_paints: [[10, [99].pack("C")]]).data,
                     "Unsupported paint format: 99")
    end

    it "raises on unsupported composite mode" do
      paint = paint_composite(source: paint_solid, backdrop: paint_solid,
                              composite_mode: 99)

      expect_corrupt(build_colr(glyph_paints: [[10, paint]]).data,
                     "Unsupported composite mode: 99")
    end

    it "raises on truncated paint tables" do
      expect_corrupt(build_colr(glyph_paints: [[10, [2].pack("C")]]).data,
                     "truncated COLR table: PaintSolid")
    end

    it "raises on BaseGlyphPaintRecord paint offsets outside the table" do
      fixture = build_colr(glyph_paints: [[10, paint_solid]])
      data = fixture.data.dup
      data[fixture.offsets[:base_glyph_list] + 6, 4] = [0x00FF_FFFF].pack("N")

      expect_corrupt(data, "Paint offset out of bounds")
    end

    it "raises on a zero BaseGlyphPaintRecord paint offset" do
      fixture = build_colr(glyph_paints: [[10, paint_solid]])
      data = fixture.data.dup
      data[fixture.offsets[:base_glyph_list] + 6, 4] = [0].pack("N")

      expect_corrupt(data, "Invalid BaseGlyphPaintRecord paint offset: 0")
    end

    it "raises on a truncated BaseGlyphList record array" do
      fixture = build_colr(glyph_paints: [[10, paint_solid]])
      data = fixture.data.dup
      data[fixture.offsets[:base_glyph_list], 4] = [1000].pack("N")

      expect_corrupt(data, "truncated COLR table: BaseGlyphList")
    end

    it "raises on out-of-range PaintColrLayers layer indices" do
      fixture = build_colr(
        glyph_paints: [[10, paint_colr_layers(num_layers: 3, first_layer_index: 0)]],
        layers: [paint_solid],
      )

      expect_corrupt(fixture.data, "PaintColrLayers layer range out of bounds")
    end

    it "raises on a zero LayerList paint offset" do
      raw_layers = [1].pack("N") + [0].pack("N")
      fixture = build_colr(
        glyph_paints: [[10, paint_colr_layers(num_layers: 1, first_layer_index: 0)]],
        layers: raw_layers,
      )

      expect_corrupt(fixture.data, "Invalid LayerList paint offset: 0")
    end

    it "raises on zero or unsupported ColorLine offsets and modes" do
      zero_offset = [4].pack("C") + offset24(0) + [0, 0, 0, 0, 0, 0].pack("s>6")
      bad_extend = paint_linear_gradient(
        color_line: color_line(extend_mode: 7, stops: []),
      )

      expect_corrupt(build_colr(glyph_paints: [[10, zero_offset]]).data,
                     "Invalid PaintLinearGradient ColorLine offset: 0")
      expect_corrupt(build_colr(glyph_paints: [[10, bad_extend]]).data,
                     "Unsupported ColorLine extend mode: 7")
    end

    it "raises on truncated ColorLine stops" do
      stop = { stop_offset_raw: 0, palette_index: 0, alpha_raw: 16_384 }
      line = color_line(stops: [stop, stop])
      truncated = line[0, line.bytesize - 4]
      paint = paint_linear_gradient(color_line: truncated)

      expect_corrupt(build_colr(glyph_paints: [[10, paint]]).data,
                     "truncated COLR table: ColorLine.colorStops")
    end

    it "raises on zero child or transform offsets" do
      zero_child = [10].pack("C") + offset24(0) + [5].pack("n")
      child = paint_solid
      zero_transform = [12].pack("C") + offset24(7) + offset24(0) + child

      expect_corrupt(build_colr(glyph_paints: [[10, zero_child]]).data,
                     "Invalid PaintGlyph paint offset: 0")
      expect_corrupt(build_colr(glyph_paints: [[10, zero_transform]]).data,
                     "Invalid PaintTransform transform offset: 0")
    end

    it "raises on out-of-bounds v1 header offsets" do
      fixture = build_colr(glyph_paints: [[10, paint_solid]])

      bad_map = fixture.data.dup
      bad_map[26, 4] = [999_999].pack("N")
      expect_corrupt(bad_map, "Invalid DeltaSetIndexMap offset")

      bad_store = fixture.data.dup
      bad_store[30, 4] = [999_999].pack("N")
      expect_corrupt(bad_store, "Invalid ItemVariationStore offset")

      bad_base_list = fixture.data.dup
      bad_base_list[14, 4] = [999_999].pack("N")
      expect_corrupt(bad_base_list, "truncated COLR table: BaseGlyphList")
    end

    it "raises on malformed ClipList structures" do
      fixture = build_colr(
        glyph_paints: [[10, paint_solid]],
        clips: [{ start: 10, end: 20,
                  box: clip_box(format: 1, x_min: 0, y_min: 0, x_max: 1, y_max: 1) }],
      )
      bad_format = fixture.data.dup
      bad_format.setbyte(fixture.offsets[:clip_list], 2)
      expect_corrupt(bad_format, "Unsupported ClipList format: 2")

      bad_box = build_colr(
        glyph_paints: [[10, paint_solid]],
        clips: [{ start: 10, end: 20,
                  box: [3].pack("C") + [0, 0, 0, 0].pack("s>4") }],
      )
      expect_corrupt(bad_box.data, "Unsupported ClipBox format: 3")

      bad_range = build_colr(
        glyph_paints: [[10, paint_solid]],
        clips: [{ start: 20, end: 10,
                  box: clip_box(format: 1, x_min: 0, y_min: 0, x_max: 1, y_max: 1) }],
      )
      expect_corrupt(bad_range.data, "Invalid ClipRecord glyph range")

      zero_box_offset = [1].pack("C") + [1].pack("N") +
        [10, 10].pack("n2") + offset24(0)
      expect_corrupt(
        build_colr(glyph_paints: [[10, paint_solid]],
                   clips: zero_box_offset).data,
        "Invalid ClipBox offset: 0",
      )

      truncated_clips = [1].pack("C") + [2].pack("N")
      expect_corrupt(
        build_colr(glyph_paints: [[10, paint_solid]],
                   clips: truncated_clips).data,
        "truncated COLR table: ClipList.clips",
      )
    end
  end

  describe "CPAL v1 integration" do
    it "resolves paint palette indices against CPAL palette entries" do
      colr = parse_v1(
        build_colr(
          glyph_paints: [[10, paint_solid(palette_index: 1, alpha_raw: 8192)]],
        ).data,
      )
      cpal = Fontisan::Tables::Cpal.read(
        build_cpal_v1(
          colors: [[255, 0, 0, 255], [0, 255, 0, 255]],
          palette_types: [0x01],
          palette_labels: [256],
          palette_entry_labels: [300, 301],
        ),
      )
      paint = colr.paint_for_glyph(10)

      expect(paint.palette_index).to eq(1)
      expect(cpal.color_at(0, paint.palette_index)).to eq("#00FF00FF")
      expect(cpal.color_record_at(0, paint.palette_index)).to eq(
        { red: 0, green: 255, blue: 0, alpha: 255 },
      )
      expect(cpal.palette_color_records(0).length).to eq(2)
      expect(cpal.light_on_dark?(0)).to be true
      expect(cpal.palette_label(0)).to eq(256)
      expect(cpal.palette_entry_label(paint.palette_index)).to eq(301)
    end

    it "recognises the COLR foreground palette index sentinel" do
      colr = parse_v1(
        build_colr(
          glyph_paints: [[10, paint_solid(palette_index: 0xFFFF)]],
        ).data,
      )
      cpal = Fontisan::Tables::Cpal.read(build_cpal_v1)
      paint = colr.paint_for_glyph(10)

      expect(paint.palette_index).to eq(0xFFFF)
      expect(cpal.foreground_palette_index?(paint.palette_index)).to be true
      expect(cpal.foreground_palette_index?(0)).to be false
      expect(Fontisan::Tables::Cpal::FOREGROUND_PALETTE_INDEX).to eq(0xFFFF)
    end
  end

  describe "paint_for_layer and validate_references" do
    def raw_base_glyph_list(records)
      header_size = 4 + (records.length * 6)
      bgl = [records.length].pack("N")
      offsets = []
      cursor = header_size
      records.map(&:last).each do |paint|
        offsets << cursor
        cursor += paint.bytesize
      end
      records.each_with_index do |(glyph_id, _), i|
        bgl << [glyph_id].pack("n") << [offsets[i]].pack("N")
      end
      bgl << records.map(&:last).join
      bgl
    end

    it "resolves a LayerList entry on demand" do
      colr = parse_v1(
        build_colr(
          glyph_paints: [[1, paint_colr_layers(num_layers: 2)]],
          layers: [paint_solid(palette_index: 0),
                   paint_glyph(glyph_id: 5,
                               child: paint_solid(palette_index: 2))],
        ).data,
      )
      layer = colr.paint_for_layer(0)
      expect(layer).to be_a(described_class::PaintSolid)
      expect(layer.palette_index).to eq(0)
      expect(colr.paint_for_layer(1)).to be_a(described_class::PaintGlyph)
      expect(colr.paint_for_layer(2)).to be_nil
      expect(colr.paint_for_layer(-1)).to be_nil
    end

    it "reports out-of-range glyph/palette references and unsorted records" do
      paint5 = paint_glyph(glyph_id: 9,
                           child: paint_solid(palette_index: 7))
      paint3 = paint_solid(palette_index: 1)
      bgl = raw_base_glyph_list([[5, paint5], [3, paint3]])
      colr = parse_v1(build_colr(glyph_paints: bgl).data)

      issues = colr.validate_references(num_glyphs: 8, palette_entries: 4)
      locations = issues.map { |i| i[:location] }
      expect(locations).to include("colr.order", "colr.glyph_id",
                                   "colr.palette_index")
      expect(issues.map { |i| i[:message] }).to include(
        a_string_including("glyph 9 >= numGlyphs 8"),
        a_string_including("palette index 7 >= numPaletteEntries 4"),
      )
      expect(colr.validate_references(num_glyphs: 10, palette_entries: 8)
        .map { |i| i[:location] }).to eq(["colr.order"])
      expect(colr.validate_references(num_glyphs: 10, palette_entries: nil)
        .map { |i| i[:location] }).not_to include("colr.palette_index")
    end

    it "allows the foreground palette index 0xFFFF" do
      colr = parse_v1(
        build_colr(
          glyph_paints: [[1, paint_solid(palette_index: 0xFFFF)]],
        ).data,
      )
      expect(colr.validate_references(num_glyphs: 2, palette_entries: 1))
        .to be_empty
    end

    it "reports varIndexBase sequences that overflow u32" do
      paint = paint_transform(
        child: paint_solid,
        transform: affine(var_index_base: 0xFFFF_FFFE),
        var: true,
      )
      colr = parse_v1(build_colr(glyph_paints: [[1, paint]]).data)
      issues = colr.validate_references(num_glyphs: 10, palette_entries: 4)
      expect(issues.map { |i| i[:location] }).to include("colr.var_index")
      expect(issues.map { |i| i[:message] }).to include(
        a_string_including("varIndexBase 4294967294 + 6 overflows u32"),
      )
    end

    it "reports overlapping clip records" do
      colr = parse_v1(
        build_colr(
          glyph_paints: [[1, paint_solid]],
          clips: [
            { start: 1, end: 3, box: clip_box(format: 1) },
            { start: 2, end: 5, box: clip_box(format: 1) },
          ],
        ).data,
      )
      issues = colr.validate_references(num_glyphs: 10, palette_entries: 4)
      expect(issues.map { |i| i[:location] }).to include("colr.clip")
      expect(issues.map { |i| i[:message] }).to include(
        a_string_including("overlaps the previous range 1..3"),
      )
    end

    it "rejects a reversed clip range at parse time" do
      expect do
        parse_v1(
          build_colr(
            glyph_paints: [[1, paint_solid]],
            clips: [{ start: 9, end: 8, box: clip_box(format: 1) }],
          ).data,
        )
      end.to raise_error(Fontisan::CorruptedTableError,
                         /Invalid ClipRecord glyph range: 9\.\.8/)
    end

    it "reports a base glyph layer range past the layer records" do
      colr = parse_v1(
        build_colr(
          v0_base_glyphs: [[1, 0, 2]],
          v0_layers: [[5, 1]],
        ).data,
      )
      issues = colr.validate_references(num_glyphs: 10, palette_entries: 4)
      expect(issues.map { |i| i[:location] }).to include("colr.paint")
      expect(issues.map { |i| i[:message] }).to include(
        a_string_including("layer range 0..2 exceeds 1 layer records"),
      )
    end
  end
end
