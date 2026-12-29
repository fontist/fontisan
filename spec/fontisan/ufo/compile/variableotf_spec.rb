# frozen_string_literal: true

require "spec_helper"
require "fontisan/ufo/compile"
require "open3"
require "json"
require_relative "../../../support/cff2_charstring_evaluator"

RSpec.describe Fontisan::Ufo::Compile::VariableOtf do
  let(:evaluator) { Fontisan::SpecHelpers::Cff2CharStringEvaluator }
  let(:default_font) do
    f = Fontisan::Ufo::Font.new
    f.info.family_name = "Test"
    f.info.units_per_em = 1000
    f.glyphs[".notdef"] = Fontisan::Ufo::Glyph.new(name: ".notdef")
    g = Fontisan::Ufo::Glyph.new(name: "A")
    g.width = 500
    g.add_unicode(0x41)
    g.add_contour(Fontisan::Ufo::Contour.new([
                                               Fontisan::Ufo::Point.new(x: 0,
                                                                        y: 0, type: "line"),
                                               Fontisan::Ufo::Point.new(x: 100,
                                                                        y: 0, type: "line"),
                                             ]))
    f.glyphs["A"] = g
    f
  end

  def make_font(x, y = nil, names: %w[A])
    f = Fontisan::Ufo::Font.new
    f.info.family_name = "Test"
    f.info.style_name = "Regular"
    f.info.version_major = 1
    f.info.version_minor = 0
    f.info.units_per_em = 1000
    notdef = Fontisan::Ufo::Glyph.new(name: ".notdef")
    notdef.width = 500
    f.glyphs[".notdef"] = notdef
    y ||= x
    names.each_with_index do |name, idx|
      g = Fontisan::Ufo::Glyph.new(name: name)
      g.width = 500
      g.add_unicode(0x41 + idx)
      g.add_contour(Fontisan::Ufo::Contour.new([
                                                 Fontisan::Ufo::Point.new(x: 0,
                                                                          y: 0, type: "line"),
                                                 Fontisan::Ufo::Point.new(x: x,
                                                                          y: 0, type: "line"),
                                                 Fontisan::Ufo::Point.new(x: x,
                                                                          y: y, type: "line"),
                                               ]))
      f.glyphs[name] = g
    end
    f
  end

  describe "#build_tables" do
    it "produces a variable OTF with fvar and STAT" do
      axes = [{ tag: "wght", min: 100, default: 400, max: 900, name_id: 256 }]
      orch = described_class.new(default_font, axes: axes)
      tables = orch.build_tables
      expect(tables).to have_key("fvar")
      expect(tables).to have_key("STAT")
      expect(tables).to have_key("CFF2")
    end
  end

  describe "variable CFF2 compilation with master locations" do
    let(:two_axes) do
      [
        { tag: "wght", min: 100, default: 400, max: 900, name_id: 256 },
        { tag: "wdth", min: 100, default: 100, max: 200, name_id: 257 },
      ]
    end

    let(:default_font) { make_font(100, 100, names: %w[A B C]) }

    def compile_font(default, masters, axes:, **)
      Dir.mktmpdir do |dir|
        path = File.join(dir, "out.otf")
        described_class.new(default, master_fonts: masters, axes: axes,
                                     **).compile(output_path: path)
        reopened = Fontisan::FontLoader.load(path)
        [reopened.table_data["CFF2"].b, path]
      end
    end

    def build_masters
      [
        { font: make_font(120, 100, names: %w[A B C]),
          location: { "wght" => 1.0 } },
        { font: make_font(100, 140, names: %w[A B C]),
          location: { "wdth" => 1.0 } },
        { font: make_font(140, 180, names: %w[A B C]),
          location: { "wght" => 1.0, "wdth" => 1.0 } },
      ]
    end

    it "derives multi-axis regions and wires subroutines" do
      masters = build_masters
      cff2, = compile_font(default_font, masters, axes: two_axes)
      sections = evaluator.read_sections(cff2)
      regions = evaluator.read_regions(cff2)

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
      expect(sections[:global_subrs]).not_to be_empty
      expect(sections[:charstrings].join.b).to include("\x1d".b)
    end

    it "produces smaller CFF2 output than the un-subroutinized build" do
      masters = build_masters
      subr_cff2, = compile_font(default_font, masters, axes: two_axes)
      plain_cff2, = compile_font(default_font, masters, axes: two_axes,
                                                        subroutinize: false)

      expect(subr_cff2.bytesize).to be < plain_cff2.bytesize
      expect(evaluator.read_sections(subr_cff2)[:global_subrs]).not_to be_empty
      expect(evaluator.read_sections(plain_cff2)[:global_subrs]).to be_empty
    end

    it "interpolates outlines at test locations after subroutinization" do
      masters = build_masters
      subr_cff2, = compile_font(default_font, masters, axes: two_axes)
      plain_cff2, = compile_font(default_font, masters, axes: two_axes,
                                                        subroutinize: false)
      model = Fontisan::Ufo::Compile::Cff2Regions.build(
        masters, axis_count: 2, axes: two_axes
      )[:model]
      subr_sections = evaluator.read_sections(subr_cff2)
      plain_sections = evaluator.read_sections(plain_cff2)
      glyph_index = default_font.glyphs.keys.index("A")

      [[0.0, 0.0], [0.5, 0.5], [1.0, 1.0]].each do |location|
        scalars = model.scalars(location)
        subr_path = evaluator.evaluate(
          subr_sections[:charstrings][glyph_index],
          global_subrs: subr_sections[:global_subrs],
          region_scalars: scalars,
        )
        plain_path = evaluator.evaluate(
          plain_sections[:charstrings][glyph_index],
          region_scalars: scalars,
        )
        expect(subr_path).to eq(plain_path)
        expect(subr_path[:path][2][:x])
          .to be_within(0.01).of(100 + 20 * location[0] +
                                 20 * location[0] * location[1])
        expect(subr_path[:path][2][:y])
          .to be_within(0.01).of(100 + 40 * location[1] +
                                 40 * location[0] * location[1])
      end
    end

    it "accepts plain master fonts with master_locations" do
      masters = [make_font(130, 130, names: %w[A B C])]
      axes = [{ tag: "wght", min: 100, default: 400, max: 900,
                name_id: 256 }]
      cff2, = compile_font(default_font, masters, axes: axes,
                                                  master_locations: [{ "wght" => 0.5 }])
      expect(evaluator.read_regions(cff2)[:regions]).to eq(
        [[{ start: 0.0, peak: 0.5, end: 1.0 }]],
      )
    end

    it "validates and interpolates with fontTools" do
      skip "fontTools not available" unless python_fonttools?

      masters = build_masters
      script = <<~PY
        import json, sys
        from fontTools.ttLib import TTFont
        from fontTools.pens.recordingPen import RecordingPen
        font = TTFont(sys.argv[1])
        cff = font["CFF2"].cff
        top = cff.topDictIndex[0]
        regions = [
            [[a.StartCoord, a.PeakCoord, a.EndCoord] for a in r.VarRegionAxis]
            for r in top.VarStore.otVarStore.VarRegionList.Region
        ]
        out = {"global_subrs": len(cff.GlobalSubrs), "regions": regions,
               "paths": {}}
        for wght, wdth in [(400, 100), (650, 150), (900, 200)]:
            pen = RecordingPen()
            font.getGlyphSet(location={"wght": wght, "wdth": wdth})["A"].draw(pen)
            out["paths"]["%d,%d" % (wght, wdth)] = [
                [op, [[float(v) for v in pt] for pt in args if isinstance(pt, tuple)]]
                for op, args in pen.value
            ]
        print(json.dumps(out))
      PY
      Dir.mktmpdir do |dir|
        path = File.join(dir, "variable.otf")
        described_class.new(default_font, master_fonts: masters,
                                          axes: two_axes).compile(output_path: path)
        stdout, stderr, status = Open3.capture3("python3", "-c", script, path)
        expect(status.success?).to be(true), stderr
        data = JSON.parse(stdout)

        expect(data["global_subrs"]).to be >= 1
        expect(data["regions"]).to eq(
          [
            [[0.0, 1.0, 1.0], [0.0, 0.0, 0.0]],
            [[0.0, 0.0, 0.0], [0.0, 1.0, 1.0]],
            [[0.0, 1.0, 1.0], [0.0, 1.0, 1.0]],
          ],
        )
        expect(data["paths"]["400,100"]).to eq(
          [["moveTo", [[0.0, 0.0]]], ["lineTo", [[100.0, 0.0]]],
           ["lineTo", [[100.0, 100.0]]], ["closePath", []]],
        )
        expect(data["paths"]["650,150"]).to eq(
          [["moveTo", [[0.0, 0.0]]], ["lineTo", [[115.0, 0.0]]],
           ["lineTo", [[115.0, 130.0]]], ["closePath", []]],
        )
        expect(data["paths"]["900,200"]).to eq(
          [["moveTo", [[0.0, 0.0]]], ["lineTo", [[140.0, 0.0]]],
           ["lineTo", [[140.0, 180.0]]], ["closePath", []]],
        )
      end
    end
  end
end
