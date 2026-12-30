# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Audit Fontspector parity checks (wave 22)" do
  let(:font_path) { "spec/fixtures/fonttools/TestTTF.ttf" }
  let(:otf_path) { "spec/fixtures/fonttools/TestOTF.otf" }
  let(:ttf) { Fontisan::FontLoader.load(font_path) }
  let(:otf) { Fontisan::FontLoader.load(otf_path) }

  def font_with(tables)
    Struct.new(:tables) do
      def has_table?(tag)
        tables.key?(tag)
      end

      def table(tag)
        tables[tag]
      end
    end.new(tables)
  end

  def base_u16(value)
    [value].pack("n")
  end

  def base_i16(value)
    [value].pack("s>")
  end

  # Minimal BASE table bytes with four baselines: icfb, icft, ideo, romn.
  # scripts are [tag, default_baseline_tag, { "icfb" => coord, ... }] pairs.
  def base_table_bytes(horiz:, vert:)
    tags = %w[icfb icft ideo romn]
    axis = lambda do |scripts|
      script_blobs = scripts.map do |_tag, default, coords|
        bv = base_u16(tags.index(default)) + base_u16(tags.length)
        bv += (0...tags.length).map { |i| 4 + (tags.length * 2) + (i * 4) }.pack("n*")
        tags.each do |t|
          bv += base_u16(1) + base_i16(coords[t])
        end
        base_u16(6) + base_u16(0) + base_u16(0) + bv
      end
      records_size = 2 + (scripts.length * 6)
      offset = records_size
      records = +""
      script_data = +""
      scripts.each_with_index do |(tag, _, _), i|
        records << tag + base_u16(offset)
        script_data << script_blobs[i]
        offset += script_blobs[i].bytesize
      end
      script_list = base_u16(scripts.length) + records + script_data
      tag_list = base_u16(tags.length) + tags.join
      base_u16(4) + base_u16(4 + tag_list.bytesize) + tag_list + script_list
    end
    h = axis.call(horiz)
    v = axis.call(vert)
    base_u16(1) + base_u16(0) + base_u16(8) + base_u16(8 + h.bytesize) + h + v
  end

  describe Fontisan::Audit::Checks::GooglefontsCjkVerticalMetricsCheck do
    it ".code returns :googlefonts/cjk_vertical_metrics" do
      expect(described_class.code).to eq(:"googlefonts/cjk_vertical_metrics")
    end

    it "skips non-CJK fonts" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
    end

    it "fails when the font lacks a family name" do
      expect { described_class.call(font_with({})) }
        .to raise_error(RuntimeError, "Font lacks a family name")
    end

    it "computes BASE bounds in single precision" do
      bounds = [[0.0, -100.0, 1000.0, 800.0], [0.0, -200.0, 1000.0, 900.0]]
      m = described_class.from_bounds(bounds, 1000.0, 900.0)
      expect(m[:h_icfb]).to eq(-150.0)
      expect(m[:h_icft]).to eq(850.0)
      expect(m[:h_ideo]).to eq(-150.0)
      expect(m[:h_idtp]).to eq(850.0)
      expect(m[:h_romn]).to eq(0.0)
      expect(m[:v_icfb]).to eq(0.0)
      expect(m[:v_icft]).to eq(1000.0)
      expect(m[:v_ideo]).to eq(0.0)
      expect(m[:v_idtp]).to eq(900.0)
      expect(m[:v_romn]).to eq(150.0)
    end

    it "renders the computed-BASE comparison table" do
      computed = {
        h_icfb: -78.34556, h_icft: 832.507, h_ideo: -122.91927, h_idtp: 877.0807,
        h_romn: 0.0, v_icfb: 39.4611, v_icft: 957.8242, v_ideo: 0.0,
        v_idtp: 1000.0, v_romn: 122.91927
      }
      table = described_class.comparison_base_table(computed, nil)
      expect(table.lines.first).to eq("| Baseline        | Computed |\n")
      expect(table.lines[1]).to eq("|-----------------|----------|\n")
      expect(table).to include("| Horizontal icfb | -78      |")
      expect(table).not_to include("BASE table")

      actual = {
        h_icfb: -74.0, h_icft: 834.0, h_ideo: -120.0, h_idtp: nil,
        h_romn: 0.0, v_icfb: 46.0, v_icft: 954.0, v_ideo: 0.0,
        v_idtp: nil, v_romn: 120.0
      }
      with_base = described_class.comparison_base_table(computed, actual)
      expect(with_base.lines.first).to eq("| Baseline        | Computed | BASE table |\n")
      expect(with_base).to include("| Horizontal idtp | 877      | N/A        |")
      expect(with_base).to include("| Vertical romn   | 122      | 120        |")
    end

    it "parses a BASE table and validates its baselines" do
      coords = { "icfb" => -74, "icft" => 834, "ideo" => -120, "romn" => 0 }
      bytes = base_table_bytes(
        horiz: [["DFLT", "ideo", coords], ["latn", "ideo", coords]],
        vert: [["DFLT", "ideo", coords], ["latn", "ideo", coords]],
      )
      table = described_class::BaseTable.from_base(bytes)
      metrics = table.get_any_metrics
      expect(metrics[:h_icfb]).to eq(-74.0)
      expect(metrics[:h_icft]).to eq(834.0)
      expect(metrics[:h_ideo]).to eq(-120.0)
      expect(metrics[:v_romn]).to eq(0.0)
      expect(metrics[:h_idtp]).to be_nil

      computed = {
        h_icfb: 0.0, h_icft: 0.0, h_ideo: 0.0, h_idtp: 0.0, h_romn: 0.0,
        v_icfb: 0.0, v_icft: 0.0, v_ideo: 0.0, v_idtp: 0.0, v_romn: 0.0
      }
      issues = []
      table.validate(issues, computed, 1000.0, 1000.0)
      messages = issues.map(&:message)
      expect(messages).to include(
        "Default baseline for script latn should be romn, but is ideo",
      )
      expect(messages).to include(
        "horizontal icft for script DFLT is 834; it should be 0 within 5% of upem",
      )
      # Square font (average width == upem): idtp is neither checked nor required.
      expect(messages.join).not_to include("idtp")

      issues = []
      table.validate(issues, computed, 800.0, 1000.0)
      expect(issues.map(&:message)).to include(
        "horizontal idtp for script DFLT should be present",
        "vertical idtp for script DFLT should be present",
      )
    end

    it "checks the CJK vertical metrics schema on a CJK font" do
      mappings = {}
      151.times { |i| mappings[0x4E00 + i] = i + 1 }
      cmap = Struct.new(:unicode_mappings).new(mappings)
      name_record = Struct.new(:name_id, :platform_id, :language_id, :string)
        .new(1, 3, 0x0409, "CJK Test")
      name = Struct.new(:name_records) do
        def decode_all_strings; end
      end.new([name_record])
      head = Struct.new(:units_per_em).new(1000)
      os2 = Struct.new(:s_typo_ascender, :s_typo_descender, :s_typo_line_gap,
                       :us_win_ascent, :us_win_descent, :fs_selection)
        .new(880, -120, 0, 1160, 288, 0)
      hhea = Struct.new(:ascent, :descent, :line_gap, :number_of_h_metrics)
        .new(1160, -288, 0, 1)
      maxp = Struct.new(:num_glyphs).new(151)
      hmtx = Struct.new(:parsed) do
        def parsed?
          parsed
        end

        def parse_with_context(_number_of_h_metrics, _num_glyphs)
          @parsed = true
        end

        def metric_for(_gid)
          { advance_width: 1000, lsb: 0 }
        end
      end.new(false)
      font = font_with(
        "name" => name, "cmap" => cmap, "head" => head, "OS/2" => os2,
        "hhea" => hhea, "maxp" => maxp, "hmtx" => hmtx
      )
      issues = described_class.call(font)
      expect(issues.first.severity).to eq("info")
      expect(issues.first.message).to start_with("Computed BASE table entries:")
      messages = issues.map(&:message)
      expect(messages).to include("OS/2 fsSelection bit 7 must be enabled")
      expect(messages).to include(
        "A BASE table with correct icfb/icft/ideo/romn baselines should be present",
      )
      expect(messages).to include("A vmtx table should be present")
      expect(messages).to include("A vhea table should be present")
      expect(messages).to include("hhea.ascent must match OS/2.sTypoAscender")
      expect(messages).to include(
        "hhea.descent must match absolute value of OS/2.sTypoDescender",
      )
      expect(issues.map(&:severity).uniq - %w[info error]).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsCjkVerticalMetricsRegressionsCheck do
    it ".code returns :googlefonts/cjk_vertical_metrics_regressions" do
      expect(described_class.code).to eq(:"googlefonts/cjk_vertical_metrics_regressions")
    end

    it "skips without remote history (network disabled)" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsVerticalMetricsRegressionsCheck do
    it ".code returns :googlefonts/vertical_metrics_regressions" do
      expect(described_class.code).to eq(:"googlefonts/vertical_metrics_regressions")
    end

    it "skips without remote history (network disabled)" do
      expect(described_class.call(ttf)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::SoftDottedCheck do
    def charstring(contours)
      path = []
      contours.times do |i|
        path << { type: :move_to, x: i * 10, y: 0 }
        path << { type: :line_to, x: (i * 10) + 5, y: 10 }
      end
      Struct.new(:path) do
        def bounding_box
          [0, 0, 100, 100]
        end
      end.new(path)
    end

    def soft_dotted_font(mappings, charstrings)
      cff = Struct.new(:charstrings) do
        def charstring_for_glyph(gid)
          charstrings[gid]
        end
      end.new(charstrings)
      cmap = Struct.new(:unicode_mappings).new(mappings)
      font_with("CFF " => cff, "cmap" => cmap)
    end

    it ".code returns :soft_dotted" do
      expect(described_class.code).to eq(:soft_dotted)
    end

    it "skips fonts with no soft-dotted characters" do
      expect(described_class.call(ttf)).to eq([])
    end

    it "warns when the dot does not disappear for soft-dotted characters" do
      # i (two contours), I and dotlessi (one contour each): not "unclear".
      mappings = { 0x69 => 10, 0x49 => 12, 0x131 => 13, 0x301 => 11,
                   0x456 => 20 }
      charstrings = { 10 => charstring(2), 12 => charstring(1),
                      13 => charstring(1) }
      font = soft_dotted_font(mappings, charstrings)
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
      expect(issues.first.category).to eq("soft_dotted")
      expect(issues.first.location).to be_nil
      expect(issues.first.message).to eq(
        "The dot of soft dotted characters used in orthographies _must_ " \
        "disappear in the following strings:\n\n* \u0456\u0301" \
        "The dot of soft dotted characters _should_ disappear in other " \
        "cases, for example:\n\n* i\u0301",
      )
    end

    it "skips when the dotted i cannot be told apart from I or dotlessi" do
      mappings = { 0x69 => 10, 0x49 => 12, 0x131 => 13, 0x301 => 11 }
      charstrings = { 10 => charstring(1), 12 => charstring(1),
                      13 => charstring(1) }
      font = soft_dotted_font(mappings, charstrings)
      expect(described_class.call(font)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsRenderOwnNameCheck do
    it ".code returns :googlefonts/render_own_name" do
      expect(described_class.code).to eq(:"googlefonts/render_own_name")
    end

    it "flags a family name whose characters are missing from cmap" do
      issues = described_class.call(ttf)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.location).to eq("name.nameID.1")
      expect(issues.first.message).to eq(
        ".notdef glyphs were found when attempting to render Test TTF",
      )
    end

    it "passes when every family-name character is mapped" do
      record = Struct.new(:name_id, :platform_id, :language_id, :string)
        .new(1, 3, 0x0409, "AB")
      name = Struct.new(:name_records) do
        def decode_all_strings; end
      end.new([record])
      cmap = Struct.new(:unicode_mappings).new({ 0x41 => 1, 0x42 => 2 })
      expect(described_class.call(font_with("name" => name, "cmap" => cmap))).to eq([])
    end

    it "fails when the font lacks a family name" do
      expect { described_class.call(font_with({})) }
        .to raise_error(RuntimeError, "Family name not found")
    end
  end

  describe Fontisan::Audit::CheckRegistry do
    it "maps each wave-22 code to its check class" do
      expect(described_class.check_for(:"googlefonts/cjk_vertical_metrics"))
        .to eq(Fontisan::Audit::Checks::GooglefontsCjkVerticalMetricsCheck)
      expect(described_class.check_for(:"googlefonts/cjk_vertical_metrics_regressions"))
        .to eq(Fontisan::Audit::Checks::GooglefontsCjkVerticalMetricsRegressionsCheck)
      expect(described_class.check_for(:"googlefonts/vertical_metrics_regressions"))
        .to eq(Fontisan::Audit::Checks::GooglefontsVerticalMetricsRegressionsCheck)
      expect(described_class.check_for(:soft_dotted))
        .to eq(Fontisan::Audit::Checks::SoftDottedCheck)
      expect(described_class.check_for(:"googlefonts/render_own_name"))
        .to eq(Fontisan::Audit::Checks::GooglefontsRenderOwnNameCheck)
    end
  end
end
