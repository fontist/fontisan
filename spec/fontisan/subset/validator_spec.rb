# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Subset::Validator do
  let(:test_ttf) { File.expand_path("../../fixtures/fonttools/TestTTF.ttf", __dir__) }
  let(:mapping) { Fontisan::Subset::GlyphMapping.new([0, 3, 4]) }
  let(:options) { Fontisan::Subset::Options.new(profile: "web") }

  def valid_subset
    font = Fontisan::FontLoader.load(test_ttf, mode: :full, lazy: false)
    builder = Fontisan::Subset::Builder.new(font, [0, 3, 4], options)
    [builder.build, builder.mapping]
  end

  it "accepts a valid assembled subset" do
    bytes, map = valid_subset
    expect do
      described_class.new(bytes, mapping: map, options: options).validate!
    end.not_to raise_error
  end

  it "rejects an output whose maxp glyph count disagrees with the mapping" do
    bytes, map = valid_subset
    corrupted = bytes.dup
    num_tables = corrupted.byteslice(4, 2).unpack1("n")
    num_tables.times do |i|
      off = 12 + (i * 16)
      next unless corrupted.byteslice(off, 4) == "maxp"

      table_off = corrupted.byteslice(off + 8, 4).unpack1("N")
      corrupted[table_off + 4, 2] = [99].pack("n")
    end

    expect do
      described_class.new(corrupted, mapping: map, options: options).validate!
    end.to raise_error(Fontisan::SubsettingError, /maxp: numGlyphs 99/)
  end

  it "rejects a truncated font" do
    bytes, map = valid_subset
    expect do
      described_class.new(bytes.byteslice(0, 100), mapping: map, options: options).validate!
    end.to raise_error(Fontisan::SubsettingError)
  end

  it "rejects a layout table with an out-of-range glyph in Coverage" do
    # GPOS: header -> LookupList -> SinglePos format 1 coverage {5}.
    lookup_list = [1, 4].pack("n2") +
      [1, 0, 1, 8].pack("n4") +
      [1, 6, 0].pack("n3") +
      [1, 1, 5].pack("n3")
    gpos = [1, 0, 0, 0, 10].pack("n5") + lookup_list

    expect do
      Fontisan::Subset::LayoutValidator.validate_gpos(gpos, 5)
    end.to raise_error(Fontisan::SubsettingError, /coverage glyph 5 >= numGlyphs/)
    expect do
      Fontisan::Subset::LayoutValidator.validate_gpos(gpos, 6)
    end.not_to raise_error
  end

  it "fails closed when layout subsetting is disabled on a font with GSUB" do
    noto = File.expand_path("../../fixtures/fonts/NotoSans/NotoSans-Regular.ttf", __dir__)
    skip "NotoSans fixture not available" unless File.exist?(noto)

    expect do
      Fontisan::Reference.subset(noto, text: "A", layout_subset: false)
    end.to raise_error(Fontisan::SubsettingError, /layout-aware subsetting is disabled/)
  end
end
