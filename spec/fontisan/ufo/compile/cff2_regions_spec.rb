# frozen_string_literal: true

require "spec_helper"
require "fontisan/ufo/compile"

RSpec.describe Fontisan::Ufo::Compile::Cff2Regions do
  def build(masters, axis_count: nil, axes: nil)
    described_class.build(masters, axis_count: axis_count, axes: axes)
  end

  let(:wght_axes) do
    [{ tag: "wght", min: 100, default: 400, max: 900, name_id: 256 }]
  end

  let(:two_axes) do
    [
      { tag: "wght", min: 100, default: 400, max: 900, name_id: 256 },
      { tag: "wdth", min: 100, default: 100, max: 200, name_id: 257 },
    ]
  end

  def master(location, font = :font)
    { font: font, location: location }
  end

  describe "single-axis regions" do
    it "derives positive and negative peak regions from master locations" do
      model = build(
        [
          master({ "wght" => 1.0 }, :bold),
          master({ "wght" => -1.0 }, :light),
        ],
        axis_count: 1, axes: wght_axes,
      )

      expect(model[:regions]).to eq(
        [
          [{ start: -1.0, peak: -1.0, end: 0.0 }],
          [{ start: 0.0, peak: 1.0, end: 1.0 }],
        ],
      )
      # Model order sorts negatives before positives
      expect(model[:locations]).to eq([[-1.0], [1.0]])
      expect(model[:masters].map { |m| m[:font] }).to eq(%i[light bold])
    end

    it "supports multiple masters on one axis and splits support boxes" do
      model = build(
        [
          master({ "wght" => 0.5 }),
          master({ "wght" => 0.75 }),
          master({ "wght" => 1.0 }),
        ],
        axis_count: 1, axes: wght_axes,
      )

      expect(model[:regions]).to eq(
        [
          [{ start: 0.0, peak: 0.5, end: 1.0 }],
          [{ start: 0.5, peak: 0.75, end: 1.0 }],
          [{ start: 0.75, peak: 1.0, end: 1.0 }],
        ],
      )
    end

    it "derives intermediate support peaks from actual normalized values" do
      model = build(
        [
          master({ "wght" => 0.25 }),
          master({ "wght" => 1.0 }),
        ],
        axis_count: 1, axes: wght_axes,
      )

      expect(model[:regions]).to eq(
        [
          [{ start: 0.0, peak: 0.25, end: 1.0 }],
          [{ start: 0.25, peak: 1.0, end: 1.0 }],
        ],
      )
    end

    it "accepts array locations and computes matching support boxes" do
      model = build(
        [master([0.5]), master([1.0])],
        axis_count: 1, axes: wght_axes,
      )
      expect(model[:regions]).to eq(
        [
          [{ start: 0.0, peak: 0.5, end: 1.0 }],
          [{ start: 0.5, peak: 1.0, end: 1.0 }],
        ],
      )
    end

    it "preserves legacy axis-index locations when no location is given" do
      legacy_masters = [
        { font: :bold, axes: wght_axes },
      ]
      model = build(legacy_masters, axis_count: 1)
      expect(model[:regions]).to eq(
        [[{ start: 0.0, peak: 1.0, end: 1.0 }]],
      )
    end
  end

  describe "multi-axis regions" do
    it "places peaks on each master's actual axes and zeros inactive axes" do
      model = build(
        [
          master({ "wght" => 1.0 }, :wght_master),
          master({ "wdth" => 1.0 }, :wdth_master),
          master({ "wght" => 1.0, "wdth" => 1.0 }, :both_master),
        ],
        axis_count: 2, axes: two_axes,
      )

      expect(model[:axis_count]).to eq(2)
      expect(model[:regions]).to eq(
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

    it "handles negative peaks on secondary axes" do
      model = build(
        [
          master({ "wght" => 1.0, "wdth" => -0.5 }),
        ],
        axis_count: 2, axes: two_axes,
      )

      expect(model[:regions]).to eq(
        [
          [
            { start: 0.0, peak: 1.0, end: 1.0 },
            { start: -1.0, peak: -0.5, end: 0.0 },
          ],
        ],
      )
    end

    it "uses axis order from axes definitions for tag-keyed locations" do
      model = build(
        [master({ "wdth" => 0.5, "wght" => 1.0 })],
        axis_count: 2, axes: two_axes,
      )
      # wght is axis 0, wdth is axis 1
      expect(model[:locations]).to eq([[1.0, 0.5]])
      expect(model[:regions].first).to eq(
        [
          { start: 0.0, peak: 1.0, end: 1.0 },
          { start: 0.0, peak: 0.5, end: 1.0 },
        ],
      )
    end

    it "preserves first-seen tag order when no axes definitions are given" do
      model = build(
        [master({ "wght" => 1.0, "wdth" => 0.5 })],
        axis_count: 2,
      )
      expect(model[:locations]).to eq([[1.0, 0.5]])
    end
  end

  describe "deduplication" do
    it "deduplicates masters with equivalent locations, keeping the first" do
      model = build(
        [
          master({ "wght" => 1.0 }, :first),
          master({ "wght" => 1.0 }, :second),
        ],
        axis_count: 1, axes: wght_axes,
      )

      expect(model[:regions].size).to eq(1)
      expect(model[:masters].map { |m| m[:font] }).to eq([:first])
    end

    it "deduplicates equivalent locations that differ only by zero axes" do
      model = build(
        [
          master({ "wght" => 1.0 }, :first),
          master({ "wght" => 1.0, "wdth" => 0.0 }, :second),
        ],
        axis_count: 2, axes: two_axes,
      )

      expect(model[:regions].size).to eq(1)
      expect(model[:masters].map { |m| m[:font] }).to eq([:first])
    end

    it "ignores masters located at the design-space origin" do
      model = build(
        [
          master({ "wght" => 0.0 }, :default_duplicate),
          master({ "wght" => 1.0 }, :bold),
        ],
        axis_count: 1, axes: wght_axes,
      )

      expect(model[:regions].size).to eq(1)
      expect(model[:masters].map { |m| m[:font] }).to eq([:bold])
    end

    it "quantizes locations to F2DOT14 precision before deduplication" do
      almost = 0.5 + 1.0 / 65_536.0
      model = build(
        [
          master({ "wght" => 0.5 }, :first),
          master({ "wght" => almost }, :second),
        ],
        axis_count: 1, axes: wght_axes,
      )

      expect(model[:regions].size).to eq(1)
      expect(model[:regions].first).to eq(
        [{ start: 0.0, peak: 0.5, end: 1.0 }],
      )
    end
  end

  describe "delta weights and support scalars" do
    it "matches fontTools VariationModel delta weights for intermediate masters" do
      model = build(
        [
          master({ "wght" => 0.5 }),
          master({ "wght" => 0.75 }),
          master({ "wght" => 1.0 }),
        ],
        axis_count: 1, axes: wght_axes,
      )

      expect(model[:delta_weights]).to eq(
        [
          { 0 => 1.0 },
          { 0 => 1.0, 1 => 0.5 },
          { 0 => 1.0 },
        ],
      )
      variation_model = model[:model]
      expect(variation_model.deltas([100, 140, 160, 180])).to eq(
        [100, 40, 40, 80],
      )
      expect(variation_model.scalars([0.75])).to eq([0.5, 1.0, 0.0])
      expect(variation_model.scalars([0.5])).to eq([1.0, 0.0, 0.0])
    end

    it "matches fontTools VariationModel delta weights for multi-axis designs" do
      model = build(
        [
          master({ "wght" => 1.0 }),
          master({ "wdth" => 1.0 }),
          master({ "wght" => 1.0, "wdth" => 1.0 }),
        ],
        axis_count: 2, axes: two_axes,
      )

      expect(model[:delta_weights]).to eq(
        [
          { 0 => 1.0 },
          { 0 => 1.0 },
          { 0 => 1.0, 1 => 1.0, 2 => 1.0 },
        ],
      )
      variation_model = model[:model]
      expect(variation_model.deltas([100, 120, 100, 140])).to eq(
        [100, 20, 0, 20],
      )
      expect(variation_model.scalars([0.5, 0.5])).to eq([0.5, 0.5, 0.25])
    end

    it "rejects out-of-range axis indices" do
      expect do
        build([master({ 2 => 1.0 })], axis_count: 2, axes: two_axes)
      end.to raise_error(ArgumentError, /out of range/)
    end
  end
end
