# frozen_string_literal: true

require "spec_helper"
require "securerandom"

RSpec.describe "Outline conversion hint-loss policy" do
  let(:tmpdir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(tmpdir) if File.exist?(tmpdir) }

  def contour
    Fontisan::Ufo::Contour.new([
                                 Fontisan::Ufo::Point.new(x: 0, y: 0, type: "line"),
                                 Fontisan::Ufo::Point.new(x: 0, y: 700, type: "line"),
                                 Fontisan::Ufo::Point.new(x: 500, y: 700, type: "line"),
                                 Fontisan::Ufo::Point.new(x: 500, y: 0, type: "line"),
                               ])
  end

  def hinted_ttf_font
    ufo = Fontisan::Ufo::Font.new
    ufo.info.units_per_em = 1000
    ufo.info.family_name = "LossTest"
    ufo.info.postscript_font_name = "LossTest-Regular"
    glyph = Fontisan::Ufo::Glyph.new(name: "A")
    glyph.width = 500
    glyph.add_unicode(0x41)
    glyph.add_contour(contour)
    glyph.tt_instructions = [0xB0, 0x01, 0x21].pack("C*")
    ufo.layers.default_layer.add(glyph)
    path = File.join(tmpdir, "loss-#{SecureRandom.hex(4)}.ttf")
    Fontisan::Ufo::Compile::TtfCompiler.new(ufo).compile(output_path: path)
    Fontisan::FontLoader.load(path)
  end

  def hinted_otf_font
    ufo = Fontisan::Ufo::Font.new
    ufo.info.units_per_em = 1000
    ufo.info.family_name = "LossTest"
    ufo.info.postscript_font_name = "LossTest-Regular"
    ufo.cff_data = {
      global_subrs_bytes: [0].pack("n"),
      private_dict_entries: { blue_values: [-20, 0, 700, 720], std_hw: 80 },
      local_subrs_bytes: nil,
    }
    glyph = Fontisan::Ufo::Glyph.new(name: "A")
    glyph.width = 500
    glyph.add_unicode(0x41)
    glyph.add_contour(contour)
    ufo.layers.default_layer.add(glyph)
    path = File.join(tmpdir, "loss-#{SecureRandom.hex(4)}.otf")
    Fontisan::Ufo::Compile::OtfCompiler.new(ufo).compile(output_path: path)
    Fontisan::FontLoader.load(path)
  end

  it "raises HintLossError for TTF -> OTF when policy is error" do
    converter = Fontisan::Converters::OutlineConverter.new
    expect do
      converter.convert(hinted_ttf_font, target_format: :otf,
                                         hint_loss: "error")
    end.to raise_error(Fontisan::HintLossError,
                       /cannot represent source hinting/)
  end

  it "warns by default and stays silent for ignore on TTF -> OTF" do
    converter = Fontisan::Converters::OutlineConverter.new
    expect do
      converter.convert(hinted_ttf_font, target_format: :otf)
    end.to output(/cannot represent source hinting/).to_stderr

    expect do
      converter.convert(hinted_ttf_font, target_format: :otf,
                                         hint_loss: "ignore")
    end.not_to output.to_stderr
  end

  it "raises HintLossError for OTF -> TTF when policy is error" do
    converter = Fontisan::Converters::OutlineConverter.new
    expect do
      converter.convert(hinted_otf_font, target_format: :ttf,
                                         hint_loss: "error")
    end.to raise_error(Fontisan::HintLossError,
                       /cannot represent source hinting/)
  end
end
