# frozen_string_literal: true

require "tempfile"
require_relative "support/corpus_paths"

# Variation-preserving outline conversion (fontist/fontisan#538):
# variable TrueType (glyf/gvar) ↔ variable OpenType/CFF2, using the corpus
# Source Sans 3 VF upright pair.
module OutlineVariationConversionCache
  module_function

  def ttf_path
    CorpusPaths.path("source-sans-3-vf-upright-ttf")
  end

  def cff2_path
    CorpusPaths.path("source-sans-3-vf-upright-cff2")
  end

  def ttf_font
    @ttf_font ||= Fontisan::FontLoader.load(ttf_path, mode: :full,
                                                      lazy: false)
  end

  def cff2_font
    @cff2_font ||= Fontisan::FontLoader.load(cff2_path, mode: :full,
                                                        lazy: false)
  end

  def ttf_to_cff2_tables
    @ttf_to_cff2_tables ||=
      Fontisan::Converters::FormatConverter.new.convert(ttf_font, :otf)
  end

  def cff2_to_ttf_tables
    @cff2_to_ttf_tables ||=
      Fontisan::Converters::FormatConverter.new.convert(cff2_font, :ttf)
  end

  # TrueType default + per-region deltas evaluated at a normalized location
  # as exact cubic commands (quadratic point splines raised to cubics).
  def ttf_cubic_commands(geometry, glyph_id, normalized)
    glyph = geometry.flatten_glyph(glyph_id)
    scalars = geometry.region_set.scalars([normalized])
    count = glyph.x.length
    xs = Array.new(count) do |index|
      glyph.x[index] + glyph.x_deltas.each_with_index.sum do |deltas, region|
        deltas[index] * scalars[region]
      end
    end
    ys = Array.new(count) do |index|
      glyph.y[index] + glyph.y_deltas.each_with_index.sum do |deltas, region|
        deltas[index] * scalars[region]
      end
    end
    linear = Fontisan::Variation::Conversion::LinearPath.cubic_commands(
      glyph.end_pts, glyph.on_curve
    )
    Fontisan::Variation::Conversion::LinearPath.evaluate_commands(
      linear, xs, ys
    )
  end

  def cff2_cubic_commands(cff2, glyph_id, normalized)
    state = Fontisan::Tables::Cff2::BlendState.new(
      cff2.var_store, [normalized]
    )
    charstring = cff2.charstring_for_glyph(glyph_id, blend_state: state)
    charstring ? charstring.path : []
  end

  def sample_path(commands, steps)
    points = []
    previous = nil
    commands.each do |command|
      case command[:type]
      when :move_to, :line_to
        points << [command[:x], command[:y]]
        previous = [command[:x], command[:y]]
      when :curve_to
        x0, y0 = previous
        1.upto(steps) do |step|
          t = step.to_f / steps
          mt = 1.0 - t
          b0 = mt**3
          b1 = 3 * mt * mt * t
          b2 = 3 * mt * t * t
          b3 = t**3
          points << [
            b0 * x0 + b1 * command[:x1] + b2 * command[:x2] +
              b3 * command[:x],
            b0 * y0 + b1 * command[:y1] + b2 * command[:y2] +
              b3 * command[:y],
          ]
        end
        previous = [command[:x], command[:y]]
      end
    end
    points
  end

  def segment_distance(point_x, point_y, start_x, start_y, end_x, end_y)
    delta_x = end_x - start_x
    delta_y = end_y - start_y
    length2 = delta_x * delta_x + delta_y * delta_y
    t = length2.zero? ? 0.0 : ((point_x - start_x) * delta_x + (point_y - start_y) * delta_y) / length2
    t = 0.0 if t.negative?
    t = 1.0 if t > 1.0
    Math.sqrt(((point_x - (start_x + t * delta_x))**2) + ((point_y - (start_y + t * delta_y))**2))
  end

  def one_sided_distance(points, polyline)
    max = 0.0
    points.each do |px, py|
      best = Float::INFINITY
      polyline.each_cons(2) do |first, second|
        distance = segment_distance(
          px, py, first[0], first[1], second[0], second[1]
        )
        best = distance if distance < best
      end
      max = best if best > max
    end
    max
  end

  def hausdorff_distance(first, second, steps: 12)
    first_polyline = sample_path(first, steps)
    second_polyline = sample_path(second, steps * 2)
    return 0.0 if first_polyline.empty? && second_polyline.empty?
    return Float::INFINITY if first_polyline.empty? ||
      second_polyline.empty?

    [
      one_sided_distance(first_polyline, second_polyline),
      one_sided_distance(second_polyline, first_polyline),
    ].max
  end

  def parse_hmtx(tables)
    hhea = tables["hhea"]
    hmtx = tables["hmtx"]
    maxp = tables["maxp"]
    num_glyphs = maxp.byteslice(4, 2).unpack1("n")
    hmetrics = hhea.byteslice(34, 2).unpack1("n")
    advances = []
    metrics_count = [hmetrics, num_glyphs].min
    metrics_count.times do |index|
      advances << hmtx.byteslice(index * 4, 2).unpack1("n")
    end
    advances << advances.last while advances.length < num_glyphs
    advances
  end
end

RSpec.describe "corpus: variable outline conversion (TTF ↔ CFF2)" do
  let(:ttf_font) { OutlineVariationConversionCache.ttf_font }
  let(:cff2_font) { OutlineVariationConversionCache.cff2_font }
  let(:ttf_to_cff2) { OutlineVariationConversionCache.ttf_to_cff2_tables }
  let(:cff2_to_ttf) { OutlineVariationConversionCache.cff2_to_ttf_tables }
  let(:locations) { [0.0, 0.5, 1.0] }

  describe "TrueType (gvar) → CFF2" do
    it "keeps the font variable with a CFF2 variation store and no glyf" do
      expect(ttf_to_cff2).not_to have_key("glyf")
      expect(ttf_to_cff2).not_to have_key("loca")
      expect(ttf_to_cff2).not_to have_key("gvar")
      expect(ttf_to_cff2).to have_key("CFF2")

      %w[fvar avar STAT HVAR MVAR].each do |tag|
        expect(ttf_to_cff2).to have_key(tag)
        expect(ttf_to_cff2[tag]).to eq(ttf_font.table_data[tag])
      end

      cff2 = Fontisan::Tables::Cff2.read(ttf_to_cff2["CFF2"])
      maxp = ttf_font.table_data["maxp"]
      expect(cff2.glyph_count).to eq(maxp.byteslice(4, 2).unpack1("n"))
      expect(cff2.var_store).not_to be_nil
      expect(cff2.var_store.regions.length).to eq(3)

      # No dangling region references.
      expect(cff2.var_store.item_region_indices).to all(all(be < cff2.var_store.regions.length))

      # Varying glyphs carry blend operators.
      blended = (0...cff2.glyph_count).count do |glyph_id|
        charstring = cff2.charstring_for_glyph(glyph_id)
        charstring && !charstring.blend_data.empty?
      end
      expect(blended).to be > 0
    end

    it "matches source outlines at multiple locations" do
      geometry = Fontisan::Variation::Conversion::TrueTypeGeometry.new(
        ttf_font.table_data,
      )
      cff2 = Fontisan::Tables::Cff2.read(ttf_to_cff2["CFF2"])
      max_difference = 0.0
      locations.each do |normalized|
        [3, 16, 36, 75, 100, 948, 1060, 1200].each do |glyph_id|
          source = OutlineVariationConversionCache.ttf_cubic_commands(
            geometry, glyph_id, normalized
          )
          converted = OutlineVariationConversionCache.cff2_cubic_commands(
            cff2, glyph_id, normalized
          )
          expect(converted.length).to eq(source.length)
          source.each_with_index do |command, index|
            keys = Fontisan::Variation::Conversion::CubicVariablePath::
              COORD_KEYS.fetch(command[:type])
            keys.each do |key|
              difference = (command[key] - converted[index][key]).abs
              max_difference = difference if difference > max_difference
            end
          end
        end
      end
      expect(max_difference).to be <= 1.0
    end

    it "carries horizontal metrics and advance variation unchanged" do
      expect(OutlineVariationConversionCache.parse_hmtx(ttf_to_cff2))
        .to eq(OutlineVariationConversionCache.parse_hmtx(ttf_font.table_data))
      expect(ttf_to_cff2["HVAR"]).to eq(ttf_font.table_data["HVAR"])
    end

    it "produces a loadable font" do
      Tempfile.create(["vf-cff2", ".otf"]) do |file|
        file.binmode
        file.write(
          Fontisan::FontWriter.write_font(ttf_to_cff2,
                                          sfnt_version: 0x4F54544F),
        )
        file.flush
        loaded = Fontisan::FontLoader.load(file.path, mode: :full,
                                                      lazy: false)
        expect(loaded.table("CFF2").glyph_count)
          .to eq(ttf_font.table("maxp").num_glyphs)
        expect(loaded.table("fvar").axes.map(&:axis_tag)).to eq(["wght"])
      end
    end
  end

  describe "CFF2 → TrueType (gvar)" do
    it "keeps the font variable with glyf/loca/gvar and no CFF2" do
      expect(cff2_to_ttf).not_to have_key("CFF2")
      expect(cff2_to_ttf).to have_key("glyf")
      expect(cff2_to_ttf).to have_key("loca")
      expect(cff2_to_ttf).to have_key("gvar")

      %w[fvar avar STAT HVAR MVAR].each do |tag|
        expect(cff2_to_ttf).to have_key(tag)
        expect(cff2_to_ttf[tag]).to eq(cff2_font.table_data[tag])
      end

      gvar = Fontisan::Tables::Gvar.read(cff2_to_ttf["gvar"])
      num_glyphs = cff2_to_ttf["maxp"].byteslice(4, 2).unpack1("n")
      expect(gvar.glyph_count).to eq(num_glyphs)
      expect(gvar.axis_count).to eq(1)
      expect(gvar.glyph_variation_data_offsets.length)
        .to eq(num_glyphs + 1)

      # maxp is TrueType 1.0 and head uses long loca offsets.
      expect(cff2_to_ttf["maxp"].byteslice(0, 4).unpack1("N"))
        .to eq(0x00010000)
      expect(cff2_to_ttf["head"].byteslice(50, 2).unpack1("s>")).to eq(1)
    end

    it "matches source outlines at multiple locations" do
      geometry = Fontisan::Variation::Conversion::TrueTypeGeometry.new(
        cff2_to_ttf,
      )
      cff2 = cff2_font.table("CFF2")
      glyph_ids = [3, 16, 36, 75, 100, 948, 1060]
      locations.each do |normalized|
        glyph_ids.each do |glyph_id|
          source = OutlineVariationConversionCache.cff2_cubic_commands(
            cff2, glyph_id, normalized
          )
          converted = OutlineVariationConversionCache.ttf_cubic_commands(
            geometry, glyph_id, normalized
          )
          distance = OutlineVariationConversionCache.hausdorff_distance(
            source, converted
          )
          expect(distance).to be <= 2.5,
                              "glyph #{glyph_id} at #{normalized}: " \
                              "#{distance}"
        end
      end
    end

    it "keeps advances and HVAR variation unchanged" do
      expect(OutlineVariationConversionCache.parse_hmtx(cff2_to_ttf))
        .to eq(OutlineVariationConversionCache.parse_hmtx(
                 cff2_font.table_data,
               ))
      expect(cff2_to_ttf["HVAR"]).to eq(cff2_font.table_data["HVAR"])
    end

    it "produces a loadable font" do
      Tempfile.create(["vf-ttf", ".ttf"]) do |file|
        file.binmode
        file.write(
          Fontisan::FontWriter.write_font(cff2_to_ttf,
                                          sfnt_version: 0x00010000),
        )
        file.flush
        loaded = Fontisan::FontLoader.load(file.path, mode: :full,
                                                      lazy: false)
        expect(loaded.table("maxp").num_glyphs)
          .to eq(cff2_font.table("maxp").num_glyphs)
        expect(loaded.table_data).to have_key("gvar")
        expect(loaded.table_data).not_to have_key("CFF2")
      end
    end
  end

  describe "failure policy and static opt-out" do
    it "raises when variation cannot be preserved for the target format" do
      converter = Fontisan::Converters::FormatConverter.new
      expect do
        converter.convert_variation_data(
          ttf_font, {}, :ttf, :type1, {}
        )
      end.to raise_error(Fontisan::VariationConversionError,
                         /Cannot preserve variation data/)
    end

    it "builds a static TTF when variation preservation is disabled" do
      tables = Fontisan::Converters::FormatConverter.new.convert(
        cff2_font, :ttf, preserve_variation: false
      )
      expect(tables).to have_key("glyf")
      expect(tables).not_to have_key("gvar")
      expect(tables).not_to have_key("CFF2")
      %w[fvar avar STAT HVAR MVAR].each do |tag|
        expect(tables).not_to have_key(tag)
      end
    end

    it "strips variation tables when converting a variable TTF to CFF1" do
      tables = Fontisan::Converters::FormatConverter.new.convert(
        ttf_font, :otf, preserve_variation: false
      )
      expect(tables).to have_key("CFF ")
      expect(tables).not_to have_key("CFF2")
      %w[fvar avar STAT gvar cvar HVAR MVAR].each do |tag|
        expect(tables).not_to have_key(tag)
      end
    end
  end
end
