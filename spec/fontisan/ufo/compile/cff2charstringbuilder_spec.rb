# frozen_string_literal: true

require "spec_helper"
require "fontisan/tables/cff"
require "fontisan/ufo/compile"
require_relative "../../../support/cff2_charstring_evaluator"

RSpec.describe Fontisan::Tables::Cff::Cff2CharStringBuilder do
  describe "operator table" do
    it "keeps hmoveto (22) in CFF2" do
      expect(described_class::OPERATORS_CFF2[:hmoveto]).to eq(22)
    end

    it "adds vsindex (15)" do
      expect(described_class::OPERATORS_CFF2[:vsindex]).to eq(15)
    end

    it "adds blend (16)" do
      expect(described_class::OPERATORS_CFF2[:blend]).to eq(16)
    end
  end

  describe ".build_variable" do
    let(:default_outline) do
      Fontisan::Models::Outline.new(
        glyph_id: 1,
        commands: [
          { type: :move_to, x: 0, y: 0 },
          { type: :line_to, x: 100, y: 0 },
          { type: :line_to, x: 100, y: 100 },
        ],
        bbox: { x_min: 0, y_min: 0, x_max: 100, y_max: 100 },
      )
    end

    let(:bold_outline) do
      Fontisan::Models::Outline.new(
        glyph_id: 1,
        commands: [
          { type: :move_to, x: 0, y: 0 },
          { type: :line_to, x: 120, y: 0 },
          { type: :line_to, x: 120, y: 120 },
        ],
        bbox: { x_min: 0, y_min: 0, x_max: 120, y_max: 120 },
      )
    end

    it "produces a non-empty charstring" do
      bytes = described_class.build_variable(
        default_outline,
        master_outlines: [bold_outline],
        num_regions: 1,
      )
      expect(bytes).not_to be_empty
    end

    it "includes blend operators (byte 16) for varying coordinates" do
      bytes = described_class.build_variable(
        default_outline,
        master_outlines: [bold_outline],
        num_regions: 1,
      )
      # The CFF2 blend operator is byte 16 (0x10)
      expect(bytes.bytes).to include(16)
    end

    it "does not include blend when deltas are all zero" do
      # Same outline as default → no deltas
      bytes = described_class.build_variable(
        default_outline,
        master_outlines: [default_outline.dup],
        num_regions: 1,
      )
      # All deltas are zero → no blend operators
      expect(bytes.bytes).not_to include(16)
    end

    it "omits glyph width from the charstring" do
      bytes = described_class.build_variable(
        default_outline,
        master_outlines: [bold_outline],
        num_regions: 1,
        width: 600,
      )
      # CFF2 widths live in hmtx; no leading 600 operand before rmoveto.
      expect(bytes.bytes[0, 2]).to eq([0 + 139, 0 + 139])
      expect(bytes.bytes).not_to include(600 + 139)
    end

    it "includes the endchar operator (byte 14)" do
      bytes = described_class.build_variable(
        default_outline,
        master_outlines: [bold_outline],
        num_regions: 1,
      )
      expect(bytes.bytes.last).to eq(14)
    end

    it "supports multiple masters" do
      light_outline = Fontisan::Models::Outline.new(
        glyph_id: 1,
        commands: [
          { type: :move_to, x: 0, y: 0 },
          { type: :line_to, x: 80, y: 0 },
          { type: :line_to, x: 80, y: 80 },
        ],
        bbox: { x_min: 0, y_min: 0, x_max: 80, y_max: 80 },
      )

      bytes = described_class.build_variable(
        default_outline,
        master_outlines: [bold_outline, light_outline],
        num_regions: 2,
      )
      # Each varying coordinate has 2 deltas → blend with region count 2
      expect(bytes.bytes).to include(16)
    end

    it "evaluates to the default and master outlines at each location" do
      evaluator = Fontisan::SpecHelpers::Cff2CharStringEvaluator
      bytes = described_class.build_variable(
        default_outline,
        master_outlines: [bold_outline],
        num_regions: 1,
      )

      default_path = evaluator.evaluate(bytes, region_scalars: [0.0])
      expect(default_path[:path]).to eq(
        [
          { type: :move_to, x: 0.0, y: 0.0 },
          { type: :line_to, x: 100.0, y: 0.0 },
          { type: :line_to, x: 100.0, y: 100.0 },
        ],
      )

      master_path = evaluator.evaluate(bytes, region_scalars: [1.0])
      expect(master_path[:path]).to eq(
        [
          { type: :move_to, x: 0.0, y: 0.0 },
          { type: :line_to, x: 120.0, y: 0.0 },
          { type: :line_to, x: 120.0, y: 120.0 },
        ],
      )

      mid_path = evaluator.evaluate(bytes, region_scalars: [0.5])
      expect(mid_path[:path][1]).to eq(
        { type: :line_to, x: 110.0, y: 0.0 },
      )
    end

    it "applies variation model delta weights to blend operands" do
      evaluator = Fontisan::SpecHelpers::Cff2CharStringEvaluator
      build_line = lambda do |x|
        Fontisan::Models::Outline.new(
          glyph_id: 1,
          commands: [
            { type: :move_to, x: 0, y: 0 },
            { type: :line_to, x: x, y: 0 },
          ],
          bbox: { x_min: 0, y_min: 0, x_max: x, y_max: 0 },
        )
      end
      masters = [
        { font: :m1, location: { "wght" => 0.5 } },
        { font: :m2, location: { "wght" => 0.75 } },
        { font: :m3, location: { "wght" => 1.0 } },
      ]
      model = Fontisan::Ufo::Compile::Cff2Regions.build(
        masters, axis_count: 1,
                 axes: [{ tag: "wght", min: 0, default: 0, max: 1000 }]
      )
      bytes = described_class.build_variable(
        build_line.call(100),
        master_outlines: [build_line.call(140), build_line.call(160),
                          build_line.call(180)],
        num_regions: 3,
        delta_weights: model[:delta_weights],
      )

      [0.0, 0.25, 0.5, 0.75, 1.0].each do |location|
        scalars = model[:model].scalars([location])
        path = evaluator.evaluate(bytes, region_scalars: scalars)
        expect(path[:path][1][:x]).to be_within(0.01).of(
          [100, 120, 140, 160, 180][(location * 4).round],
        )
      end
    end

    it "encodes curve control points as relative rrcurveto operands" do
      evaluator = Fontisan::SpecHelpers::Cff2CharStringEvaluator
      make_outline = lambda do |p1, p2, p3|
        Fontisan::Models::Outline.new(
          glyph_id: 1,
          commands: [
            { type: :move_to, x: 0, y: 0 },
            { type: :curve_to, cx1: p1[0], cy1: p1[1],
              cx2: p2[0], cy2: p2[1],
              x: p3[0], y: p3[1] },
          ],
          bbox: { x_min: 0, y_min: 0, x_max: p3[0], y_max: p3[1] },
        )
      end
      default = make_outline.call([100, 0], [200, 100], [300, 100])
      bold = make_outline.call([120, 0], [220, 120], [320, 120])
      bytes = described_class.build_variable(
        default, master_outlines: [bold], num_regions: 1
      )

      expect(evaluator.evaluate(bytes, region_scalars: [0.0])[:path])
        .to eq(
          [
            { type: :move_to, x: 0.0, y: 0.0 },
            { type: :curve_to, x1: 100.0, y1: 0.0, x2: 200.0, y2: 100.0,
              x: 300.0, y: 100.0 },
          ],
        )
      expect(evaluator.evaluate(bytes, region_scalars: [1.0])[:path])
        .to eq(
          [
            { type: :move_to, x: 0.0, y: 0.0 },
            { type: :curve_to, x1: 120.0, y1: 0.0, x2: 220.0, y2: 120.0,
              x: 320.0, y: 120.0 },
          ],
        )
    end
  end
end
