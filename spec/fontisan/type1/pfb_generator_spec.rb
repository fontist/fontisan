# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Type1::PFBGenerator do
  let(:font_path) { font_fixture_path("URWBase35", "C059-Bold.ttf") }
  let(:font) { Fontisan::FontLoader.load(font_path) }

  describe ".generate" do
    it "writes the source OS/2 weight class name in the PFB header" do
      expect(font.table("OS/2").us_weight_class).to eq(700)

      pfb = described_class.generate(font)

      expect(pfb).to include("/Weight (Bold) def")
    end
  end
end
