# frozen_string_literal: true

require "spec_helper"
require "securerandom"

RSpec.describe Fontisan::Hints::CffHintVerifier do
  let(:source_path) do
    font_fixture_path("SourceSans3", "SourceSans3-Regular.otf")
  end
  let(:tmpdir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(tmpdir) if File.exist?(tmpdir) }

  # Build a real OpenType/CFF font from crafted charstrings. The base
  # fixture supplies valid head/hhea/maxp/etc. tables; only CFF is replaced.
  def build_cff_font(charstrings:, private_entries: {})
    base = Fontisan::FontLoader.load(source_path)
    ufo = Fontisan::Ufo::Font.new
    ufo.info.postscript_font_name = "TestCFF"
    ufo.cff_data = {
      global_subrs_bytes: [0].pack("n"),
      private_dict_entries: private_entries,
      local_subrs_bytes: nil,
    }
    glyphs = charstrings.each_with_index.map do |bytes, index|
      name = index.zero? ? ".notdef" : "g#{index}"
      glyph = Fontisan::Ufo::Glyph.new(name: name)
      glyph.cff_charstring = bytes.is_a?(Array) ? bytes.pack("C*") : bytes.b
      ufo.layers.default_layer.add(glyph)
      glyph
    end
    cff_bytes = Fontisan::Ufo::Compile::Cff.build(ufo, glyphs: glyphs)
    tables = base.table_data.dup
    tables["CFF "] = cff_bytes
    path = File.join(tmpdir, "test-#{SecureRandom.hex(4)}.otf")
    Fontisan::FontWriter.write_to_file(tables, path)
    Fontisan::FontLoader.load(path)
  end

  def verify(charstrings:, private_entries: {})
    font = build_cff_font(charstrings: charstrings,
                          private_entries: private_entries)
    described_class.new.verify_font(font)
  end

  describe "real CFF font" do
    it "reports no errors for SourceSans3-Regular.otf" do
      font = Fontisan::FontLoader.load(source_path)
      findings = described_class.new.verify_font(font)
      expect(findings.select { |f| f.severity == "error" }).to be_empty
    end
  end

  describe "hint operators" do
    let(:hintmask_endchar) { [139, 203, 1, 19, 0x80, 14] }

    it "accepts a well-formed hstem + hintmask charstring" do
      findings = verify(charstrings: [hintmask_endchar,
                                      hintmask_endchar])
      expect(findings).to be_empty
    end

    it "reports a truncated hintmask" do
      findings = verify(charstrings: [[139, 203, 1, 19], hintmask_endchar])
      expect(findings.map(&:message)).to include(
        a_string_matching(/truncated hintmask: needs 1 mask byte\(s\), got 0/),
      )
    end

    it "reports hintmask with no stem hints" do
      findings = verify(charstrings: [[19, 14], hintmask_endchar])
      expect(findings.map(&:message)).to include(
        a_string_matching(/hintmask used with no stem hints/),
      )
    end

    it "reports malformed stem operand counts" do
      # vmoveto (sets width_seen), then three hstem operands.
      bytes = [139, 4, 139, 203, 140, 1, 14]
      findings = verify(charstrings: [bytes, hintmask_endchar])
      expect(findings.map(&:message)).to include(
        a_string_matching(/stem operator hstem has 3 coordinate operand/),
      )
    end

    it "reports out-of-range subroutine calls" do
      findings = verify(charstrings: [[139, 10, 14], hintmask_endchar])
      expect(findings.map(&:message)).to include(
        a_string_matching(/callsubr used but local subrs are missing/),
      )
    end
  end

  describe "Private DICT hint parameters" do
    let(:charstrings) { [[14], [14]] }

    it "reports odd BlueValues" do
      findings = verify(charstrings: charstrings,
                        private_entries: { blue_values: [0] })
      expect(findings.map(&:message)).to include(
        a_string_matching(/BlueValues has odd length 1/),
      )
    end

    it "reports non-positive StdHW" do
      findings = verify(charstrings: charstrings,
                        private_entries: { std_hw: 0 })
      expect(findings.map(&:message)).to include(
        a_string_matching(/StdHW must be positive/),
      )
    end
  end
end
