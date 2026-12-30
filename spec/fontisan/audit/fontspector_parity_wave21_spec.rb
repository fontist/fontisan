# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Audit Fontspector parity checks (wave 21)" do
  let(:font_path) { "spec/fixtures/fonttools/TestTTF.ttf" }
  let(:otf_path) { "spec/fixtures/fonttools/TestOTF.otf" }
  let(:vf_path) { "spec/fixtures/fonts/MonaSansVF/MonaSansMonoVF[wght].ttf" }
  let(:ttf) { Fontisan::FontLoader.load(font_path) }
  let(:otf) { Fontisan::FontLoader.load(otf_path) }
  let(:vf) { Fontisan::FontLoader.load(vf_path) }

  describe Fontisan::Audit::Checks::SuspiciousSidebearingsCheck do
    it ".code returns :suspicious_sidebearings" do
      expect(described_class.code).to eq(:suspicious_sidebearings)
    end

    it "passes on static fonts" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
    end

    it "returns an Array of issues on a variable font" do
      issues = described_class.call(vf)
      expect(issues).to be_an(Array)
      issues.each do |issue|
        expect(issue.category).to eq("suspicious_sidebearings")
        expect(issue.severity).to eq("warning")
      end
    end

    it "flags z-score outliers with the Fontspector message format" do
      # 102 glyphs: one varies by 100 units at the only non-default location;
      # z-score is sqrt(101) > 10.
      measurements = Array.new(102) { |gid| [gid.zero? ? 100.0 : 0.0] }
      glyph_names = Array.new(102) { |gid| "g#{gid}" }
      issues = described_class.detect_outliers(
        measurements, glyph_names, ["wght=900.00"], 10.0,
        "advance widths", "gvar"
      )
      expect(issues.size).to eq(1)
      issue = issues.first
      expect(issue.severity).to eq("warning")
      expect(issue.category).to eq("suspicious_sidebearings")
      expect(issue.location).to eq("gvar")
      expect(issue.message).to match(
        /\AGlyph "g0" has suspiciously high variation \(z-score 10\.\d\d\) in advance widths at locations:\n    wght=900\.00\z/,
      )
    end

    it "returns no issues when every glyph varies identically" do
      measurements = Array.new(10) { [5.0] }
      issues = described_class.detect_outliers(
        measurements, Array.new(10) { |gid| "g#{gid}" }, ["wght=900.00"],
        10.0, "advance widths", "gvar"
      )
      expect(issues).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::TabularKerningCheck do
    it ".code returns :tabular_kerning" do
      expect(described_class.code).to eq(:tabular_kerning)
    end

    it "passes on fonts without a kern feature" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
    end

    it "flags kerning between a same-width symbol and tabular numerals" do
      tables = {
        "maxp" => "\x00\x00\x00\x00\x00\x0c".b,
        "hhea" => ("\x00".b * 34) + [12].pack("n"),
        "hmtx" => ([500, 0].pack("n s>") * 12),
        "GPOS" => tabular_gpos_bytes,
      }
      mappings = {}
      (0x30..0x39).each_with_index { |cp, index| mappings[cp] = index + 1 }
      mappings[0x24] = 11
      cmap = Struct.new(:unicode_mappings).new(mappings)
      maxp = Struct.new(:num_glyphs).new(12)
      font = Struct.new(:tables, :cmap, :maxp) do
        def has_table?(tag)
          tables.key?(tag) || tag == "cmap"
        end

        def table_data(tag)
          tables[tag]
        end

        def table(tag)
          return cmap if tag == "cmap"
          return maxp if tag == "maxp"

          tables[tag]
        end

        def table_names
          tables.keys
        end
      end.new(tables, cmap, maxp)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      issue = issues.first
      expect(issue.severity).to eq("error")
      expect(issue.location).to eq("GPOS.lookups")
      expect(issue.message).to eq("Kerning between glyph11 and glyph1")
    end
  end

  describe Fontisan::Audit::Checks::HintingImpactCheck do
    it ".code returns :hinting_impact" do
      expect(described_class.code).to eq(:hinting_impact)
    end

    it "reports the hinted/dehinted size impact for a hinted font" do
      issues = described_class.call(ttf)
      expect(issues.size).to eq(1)
      issue = issues.first
      expect(issue.severity).to eq("info")
      expect(issue.category).to eq("hinting_impact")
      expect(issue.location).to eq("glyf")
      expect(issue.message).to include("Hinting filesize impact:")
      expect(issue.message).to include(" | Dehinted Size |")
      expect(issue.message).to include(" | Hinted Size   |")
      expect(issue.message).to include(" | Change        |")
    end

    it "passes on an unhinted font" do
      expect(described_class.call(otf)).to eq([])
    end

    it "measures the sfnt table payloads and removes hint tables" do
      tables = { "fpgm" => ("\x00".b * 10), "head" => ("\x00".b * 4) }
      font = Struct.new(:tables) do
        def has_table?(tag)
          tables.key?(tag)
        end

        def table_data(tag)
          tables[tag]
        end

        def table_names
          tables.keys
        end
      end.new(tables)
      # 12 header + 16 * 2 entries + 14 payload bytes = 58 hinted bytes.
      # Removing fpgm removes 16 + 10 = 26 bytes, leaving 32.
      issue = described_class.call(font).first
      expect(issue.message).to include(" | Dehinted Size | 32 |")
      expect(issue.message).to include(" | Hinted Size   | 58   |")
      expect(issue.message).to include(" | Increase      | 26      |")
    end
  end

  describe Fontisan::Audit::Checks::FreetypeRasterizerCheck do
    it ".code returns :freetype_rasterizer" do
      expect(described_class.code).to eq(:freetype_rasterizer)
    end

    it "passes on fonts whose mapped glyph decodes" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
    end

    it "reports a parse failure as a freetype-crash style error" do
      font = Struct.new(:name) do
        def has_table?(_tag)
          raise "outline table unreadable"
        end
      end.new("broken")
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.message).to eq("outline table unreadable")
    end
  end

  describe Fontisan::Audit::Checks::InterpolationIssuesCheck do
    it ".code returns :interpolation_issues" do
      expect(described_class.code).to eq(:interpolation_issues)
    end

    it "returns no issues (interpolatable geometry suite is not ported)" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
      expect(described_class.call(vf)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::VarfontDuplexedAxisReflowCheck do
    it ".code returns :varfont/duplexed_axis_reflow" do
      expect(described_class.code).to eq(:"varfont/duplexed_axis_reflow")
    end

    it "skips fonts without GRAD or ROND axes" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
    end

    it "flags a GRAD tuple that moves the advance-width phantom point" do
      tables = reflow_tables
      font = Struct.new(:tables) do
        def has_table?(tag)
          tables.key?(tag)
        end

        def table_data(tag)
          tables[tag]
        end

        def table_names
          tables.keys
        end

        def table(tag)
          nil if tag != "cmap"
        end
      end.new(tables)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      issue = issues.first
      expect(issue.severity).to eq("error")
      expect(issue.category).to eq("varfont/duplexed_axis_reflow")
      expect(issue.location).to eq("gvar")
      expect(issue.message).to include("duplexed axis GRAD")
      expect(issue.message).to include("glyph0 at position GRAD=1")
    end
  end

  def tabular_gpos_bytes
    subtable = [1, 12, 0x0004, 0, 1, 18].pack("n*") +
      [1, 1, 11].pack("n*") +
      [1, 1].pack("n*") + [-50].pack("s>")
    feature_list = [1].pack("n") + "kern".b + [8].pack("n") +
      [0, 1, 0].pack("n*")
    lookup_list = [1, 4].pack("n*") + [2, 0, 1, 8].pack("n*") +
      subtable
    [0x0001_0000].pack("N") + [0, 10, 24].pack("n*") +
      feature_list + lookup_list
  end

  def reflow_tables
    fvar_axis = "GRAD".b + [0, 0, 6_553_600].pack("l>*") + [0, 256].pack("n*")
    fvar = [1, 0, 16, 0, 1, 20, 0, 8].pack("n*") + fvar_axis
    gvar_header = [1, 0, 1, 0].pack("n*") + [0].pack("N") +
      [1, 1].pack("n*") + [28].pack("N")
    gvar_offsets = [0, 22].pack("N*")
    gvar_data = [1, 10].pack("n*") + [12, 0x8000].pack("n*") +
      [0x4000].pack("s>") +
      [0x04, 0, 0, 5, 0, 0].pack("C*") +
      [0x04, 0, 0, 0, 0, 0].pack("C*")
    glyph = [1].pack("s>") + [0, 0, 0, 0].pack("s>*") +
      [0].pack("n") + [0].pack("n") + [0x31, 0].pack("C*")
    {
      "maxp" => [0, 0, 1].pack("n*"),
      "head" => ("\x00".b * 50) + [0].pack("s>") + "\x00\x00".b,
      "loca" => [0, 8].pack("n*"),
      "glyf" => glyph,
      "hhea" => ("\x00".b * 34) + [1].pack("n"),
      "hmtx" => [100].pack("n") + [0].pack("s>"),
      "fvar" => fvar,
      "gvar" => gvar_header + gvar_offsets + gvar_data,
    }
  end
end
