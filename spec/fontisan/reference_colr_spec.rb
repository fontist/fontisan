# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

# Reference.read includes a `colr` section when the COLR table is available:
# the parsed v0/v1 structure, the resolved v1 paint graphs and clip boxes, and
# the variation-offset flags (the same document the Rust engine's `read.rs`
# emits for the C ABI / native tiers).
RSpec.describe "Reference.read COLR section" do
  let(:ttf_path) { fixture_path("fonttools/TestTTF.ttf") }

  def offset24(value)
    [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF].pack("C3")
  end

  # COLR v1 at a fixed layout: header 34; BaseGlyphList at 34 (glyph 1 ->
  # PaintGlyph(5) over PaintSolid(palette 1, alpha 0x2000)); ClipList at 55
  # (1..4 -> ClipBoxFormat1 -5,-6..50,60).
  def colr_v1_bytes
    header = [1, 0, 0, 0, 0, 34, 0, 55, 0, 0].pack("nnNNnN5")
    bgl = [1].pack("N") + [1].pack("n") + [10].pack("N") +
      [10].pack("C") + offset24(6) + [5].pack("n") +
      [2].pack("C") + [1].pack("n") + [0x2000].pack("s>")
    clip = [1].pack("C") + [1].pack("N") +
      [1, 4].pack("n2") + offset24(12) +
      [1].pack("C") + [-5, -6, 50, 60].pack("s>4")
    header + bgl + clip
  end

  def cpal_bytes
    [0, 2, 1, 2, 14].pack("nnnnN") + [0].pack("n") +
      [0, 0, 0, 255, 30, 0, 0, 255].pack("C8")
  end

  def font_with_colr
    base = Fontisan::FontLoader.load(ttf_path).table_data.dup
    base["COLR"] = colr_v1_bytes
    base["CPAL"] = cpal_bytes
    Fontisan::FontWriter.write_font(base)
  end

  it "includes the parsed COLR v1 paint graph in the read document" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "colr.ttf")
      File.binwrite(path, font_with_colr)
      face = Fontisan::Reference.read(path, mode: :full, lazy: false).first
      colr = face.data["colr"]

      expect(colr).to include(
        "version" => 1,
        "num_color_glyphs" => 1,
        "color_glyph_ids" => [1],
        "base_glyph_records" => [],
        "layer_records" => [],
        "has_var_index_map" => false,
        "has_item_variation_store" => false,
      )
      paint = colr["base_glyph_paint_records"].first
      expect(paint).to include("glyph_id" => 1)
      expect(paint["paint"]).to eq(
        "format" => 10,
        "glyph_id" => 5,
        "paint" => {
          "format" => 2,
          "palette_index" => 1,
          "alpha_raw" => 0x2000,
        },
      )
      expect(colr["clip_list"]).to eq(
        "format" => 1,
        "clips" => [{
          "start_glyph_id" => 1,
          "end_glyph_id" => 4,
          "clip_box" => {
            "format" => 1,
            "x_min" => -5,
            "y_min" => -6,
            "x_max" => 50,
            "y_max" => 60,
          },
        }],
      )
    end
  end

  it "omits the colr section in metadata mode and without a COLR table" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "colr.ttf")
      File.binwrite(path, font_with_colr)
      face = Fontisan::Reference.read(path, mode: :metadata, lazy: true).first
      expect(face.data).not_to have_key("colr")

      plain = File.join(dir, "plain.ttf")
      File.binwrite(plain, File.binread(ttf_path))
      face = Fontisan::Reference.read(plain, mode: :full, lazy: false).first
      expect(face.data).not_to have_key("colr")
    end
  end

  # COLR v1 whose base glyph paint is a 2^levels-1 node diamond DAG: every
  # PaintComposite points both source and backdrop at the next node.
  def diamond_colr_bytes(levels)
    header = [1, 0, 0, 0, 0, 34, 0, 0, 0, 0].pack("nnNNnN5")
    bgl = [1].pack("N") + [1].pack("n") + [10].pack("N")
    node = [32].pack("C") + offset24(8) + [3].pack("C") + offset24(8)
    solid = [2].pack("C") + [0].pack("n") + [0x4000].pack("s>")
    header + bgl + (node * levels) + solid
  end

  it "bounds shared paint DAGs by the node budget instead of expanding them" do
    bytes = diamond_colr_bytes(17)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "diamond.ttf")
      base = Fontisan::FontLoader.load(ttf_path).table_data.dup
      base["COLR"] = bytes
      File.binwrite(path, Fontisan::FontWriter.write_font(base))
      face = Fontisan::Reference.read(path, mode: :full, lazy: false).first
      expect(face.data["colr"]).to eq(
        "error" => "Fontisan::CorruptedTableError",
      )
    end

    # The parser caches by offset, so validation walks the 18 distinct nodes
    # once (no exponential blowup).
    colr = Fontisan::Tables::Colr.read(bytes)
    expect(colr.validate_references(num_glyphs: 6, palette_entries: 2))
      .to be_empty
  end
end
