# frozen_string_literal: true

require "spec_helper"

# Helpers for building small in-memory fonts without RSpec doubles.
module Wave19Fixtures
  module_function

  def fake_font(tables: {}, data: {})
    Struct.new(:tables, :data) do
      def has_table?(tag)
        tables.key?(tag) || data.key?(tag)
      end

      def table(tag)
        tables[tag]
      end

      def table_data(tag)
        data[tag]
      end
    end.new(tables, data)
  end

  def cmap(mappings)
    Struct.new(:unicode_mappings).new(mappings)
  end

  def maxp(num_glyphs)
    Struct.new(:num_glyphs).new(num_glyphs)
  end

  def os2(version: 4, ascender: 750, descender: -250, x_height: 500,
          cap_height: 700)
    Struct.new(:version, :s_typo_ascender, :s_typo_descender, :sx_height,
               :s_cap_height, :fs_selection).new(
                 version, ascender, descender, x_height, cap_height, 0
               )
  end

  def head(mac_style: 0)
    Struct.new(:mac_style).new(mac_style)
  end

  def post(italic_angle: 0.0)
    Struct.new(:italic_angle).new(italic_angle)
  end

  def hhea(number_of_h_metrics: 1)
    Struct.new(:number_of_h_metrics).new(number_of_h_metrics)
  end

  def hmtx(advances)
    Struct.new(:advances) do
      def parsed?
        true
      end

      def metric_for(gid)
        advance = advances[gid]
        return nil if advance.nil?

        { advance_width: advance, lsb: 0 }
      end
    end.new(advances)
  end

  # CFF table whose charstrings are the given paths (gid => path commands).
  def cff_table(paths)
    Struct.new(:paths) do
      def charstring_for_glyph(gid)
        path = paths[gid]
        return nil unless path

        Struct.new(:path).new(path)
      end
    end.new(paths)
  end

  def cff_path(*cmds)
    cmds.map do |cmd|
      case cmd[0]
      when :move_to
        { type: :move_to, x: cmd[1], y: cmd[2] }
      when :line_to
        { type: :line_to, x: cmd[1], y: cmd[2] }
      when :curve_to
        { type: :curve_to, x1: cmd[1], y1: cmd[2], x2: cmd[3], y2: cmd[4],
          x: cmd[5], y: cmd[6] }
      end
    end
  end

  # A CFF font with the given paths, cmap mappings, and extra tables/data.
  def cff_font(paths, mappings: {}, num_glyphs: nil, tables: {}, data: {})
    num = num_glyphs || (paths.keys.max || -1) + 1
    base = {
      "CFF " => cff_table(paths),
      "cmap" => cmap(mappings),
      "maxp" => maxp(num),
    }
    fake_font(tables: base.merge(tables), data: data)
  end

  # GDEF table with GlyphClassDef format 2 assigning class 3 (mark) to the
  # given glyph ids.
  def gdef_mark_class(glyph_ids)
    ranges = glyph_ids.flat_map { |g| [g, g, 3] }
    class_def = [2, glyph_ids.length].pack("n2") + ranges.pack("n*")
    ([1, 0, 12, 0, 0, 0].pack("n6") + class_def).b
  end

  # GSUB with an smcp feature referencing one SingleSubst format 2 lookup
  # (lhs_gid => substitute_gid).
  def gsub_smcp(glyph_map)
    pairs = glyph_map.to_a
    n = pairs.length
    coverage = ([1, n].pack("n2") + pairs.map(&:first).pack("n*")).b
    subtable_len = 6 + 2 * n
    subtable = ([2, subtable_len, n].pack("n3") +
                pairs.map(&:last).pack("n*")).b + coverage
    lookup = ([1, 0, 1, 8].pack("n4") + subtable).b
    lookup_list = ([1, 4].pack("n2") + lookup).b
    feature_list = ([1].pack("n") + "smcp".b +
                    [8].pack("n") + [0, 1, 0].pack("n3")).b
    feature_off = 10
    lookup_off = feature_off + feature_list.bytesize
    header = [1, 0, 0, feature_off, lookup_off].pack("n5").b
    header + feature_list + lookup_list
  end

  # GSUB with a single script tag in the ScriptList.
  def gsub_script(script_tag)
    header = [1, 0, 10, 0, 0].pack("n5").b
    script_list = ([1].pack("n") + script_tag.b + [8].pack("n")).b
    header + script_list
  end
end

RSpec.describe "fontspector parity wave 19" do
  let(:ttf) { Fontisan::FontLoader.load("spec/fixtures/fonttools/TestTTF.ttf") }
  let(:otf) { Fontisan::FontLoader.load("spec/fixtures/fonttools/TestOTF.otf") }

  describe Fontisan::Audit::Checks::OutlineAlignmentMissCheck do
    it ".code returns :outline_alignment_miss" do
      expect(described_class.code).to eq(:outline_alignment_miss)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags a point 1 unit off the baseline" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path(
          [:move_to, 0, 1], [:line_to, 100, 1], [:line_to, 100, 200],
          [:line_to, 0, 200]
        ) },
        mappings: { 0x0041 => 0 },
        tables: { "OS/2" => Wave19Fixtures.os2 },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
      expect(issues.first.message).to include("X=0,Y=1 (should be at baseline 0?)")
      expect(issues.first.message).to include("* - glyph0 (U+0041):")
    end

    it "warns about the OS/2 version when cap height is absent" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path([:move_to, 0, 0], [:line_to, 100, 0]) },
        tables: {
          "OS/2" => Wave19Fixtures.os2(
            version: 0, x_height: nil, cap_height: nil,
          ),
        },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
      expect(issues.first.message).to include("OS/2 table version is only 0")
    end
  end

  describe Fontisan::Audit::Checks::OutlineColinearVectorsCheck do
    it ".code returns :outline_colinear_vectors" do
      expect(described_class.code).to eq(:outline_colinear_vectors)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags consecutive colinear line segments" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path(
          [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 200, 0],
          [:line_to, 200, 100]
        ) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
      expect(issues.first.message).to include(
        "from (0.0, 0.0) to (100.0, 0.0) is colinear with segment " \
        "from (100.0, 0.0) to (200.0, 0.0)",
      )
    end

    it "skips variable fonts" do
      font = Wave19Fixtures.fake_font(tables: { "fvar" => true })
      expect(described_class.call(font)).to be_empty
    end
  end

  describe Fontisan::Audit::Checks::OutlineDirectionCheck do
    it ".code returns :outline_direction" do
      expect(described_class.code).to eq(:outline_direction)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags a counter-clockwise CFF outer contour" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path(
          [:move_to, 0, 0], [:line_to, 0, 100], [:line_to, 100, 100],
          [:line_to, 100, 0]
        ) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include(
        "glyph0 has a clockwise outer contour",
      )
    end

    it "flags a single-point path with no bounds" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path([:move_to, 5, 5]) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include(
        "glyph0 has a path with no bounds (probably a single point)",
      )
    end
  end

  describe Fontisan::Audit::Checks::OutlineJaggySegmentsCheck do
    it ".code returns :outline_jaggy_segments" do
      expect(described_class.code).to eq(:outline_jaggy_segments)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags a sharp segment angle" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path(
          [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 0, 1]
        ) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
      expect(issues.first.message).to include(" = ")
      expect(issues.first.message).to include(" degrees")
    end

    it "skips variable fonts" do
      font = Wave19Fixtures.fake_font(tables: { "fvar" => true })
      expect(described_class.call(font)).to be_empty
    end
  end

  describe Fontisan::Audit::Checks::OutlineSemiVerticalCheck do
    it ".code returns :outline_semi_vertical" do
      expect(described_class.code).to eq(:outline_semi_vertical)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags a nearly horizontal line" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path(
          [:move_to, 0, 0], [:line_to, 1000, 1], [:line_to, 1000, 100]
        ) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include("expected: 0.00 degrees")
    end

    it "skips italic fonts" do
      font = Wave19Fixtures.fake_font(
        tables: {
          "post" => Wave19Fixtures.post(italic_angle: -10.0),
        },
      )
      expect(described_class.call(font)).to be_empty
    end
  end

  describe Fontisan::Audit::Checks::OutlineShortSegmentsCheck do
    it ".code returns :outline_short_segments" do
      expect(described_class.code).to eq(:outline_short_segments)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags a 2-unit line segment" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path(
          [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 100, 2],
          [:line_to, 0, 2]
        ) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include(
        "contains a short segment Line(Line { p0: (100.0, 0.0), " \
        "p1: (100.0, 2.0) })",
      )
    end

    it "skips variable fonts" do
      font = Wave19Fixtures.fake_font(tables: { "fvar" => true })
      expect(described_class.call(font)).to be_empty
    end
  end

  describe Fontisan::Audit::Checks::OverlappingPathSegmentsCheck do
    it ".code returns :overlapping_path_segments" do
      expect(described_class.code).to eq(:overlapping_path_segments)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags a segment repeated in the same glyph" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path(
          [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 100, 100],
          [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 0, 100]
        ) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include(
        "Line(Line { p0: (0.0, 0.0), p1: (100.0, 0.0) }) has the same " \
        "coordinates as a previous segment",
      )
    end
  end

  describe Fontisan::Audit::Checks::MissingSmallCapsGlyphsCheck do
    it ".code returns :missing_small_caps_glyphs" do
      expect(described_class.code).to eq(:missing_small_caps_glyphs)
    end

    it "passes on a font with no smcp or c2sc features" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags lowercase letters not substituted by smcp" do
      font = Wave19Fixtures.fake_font(
        tables: {
          "maxp" => Wave19Fixtures.maxp(6),
          "cmap" => Wave19Fixtures.cmap(0x61 => 1, 0x62 => 2, 0x41 => 3),
        },
        data: { "GSUB" => Wave19Fixtures.gsub_smcp(1 => 5) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(2)
      smcp = issues.find { |i| i.message.include?("smcp substitutions") }
      expect(smcp.severity).to eq("error")
      expect(smcp.message).to include("* glyph2")
      expect(smcp.message).not_to include("* glyph1")
      c2sc = issues.find { |i| i.message.include?("c2sc substitutions") }
      expect(c2sc.message).to include("* glyph3")
    end
  end

  describe Fontisan::Audit::Checks::OverlapsBitCheck do
    it ".code returns :overlaps_bit" do
      expect(described_class.code).to eq(:overlaps_bit)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags overlapping CFF contours (no overlaps bit exists)" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path(
          # two same-orientation overlapping squares
          [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 100, 100],
          [:line_to, 0, 100],
          [:move_to, 50, 50], [:line_to, 150, 50], [:line_to, 150, 150],
          [:line_to, 50, 150]
        ) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
      expect(issues.first.message).to start_with(
        "The following glyphs have overlaps but the overlaps bit is not set:\n",
      )
      expect(issues.first.message).to include("* glyph0")
    end

    it "does not flag disjoint contours" do
      font = Wave19Fixtures.cff_font(
        { 0 => Wave19Fixtures.cff_path(
          [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 100, 100],
          [:line_to, 0, 100],
          [:move_to, 200, 200], [:line_to, 300, 200], [:line_to, 300, 300],
          [:line_to, 200, 300]
        ) },
      )
      expect(described_class.call(font)).to be_empty
    end
  end

  describe Fontisan::Audit::Checks::UnreachableGlyphsCheck do
    it ".code returns :unreachable_glyphs" do
      expect(described_class.code).to eq(:unreachable_glyphs)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags glyphs with no codepoint or substitution" do
      font = Wave19Fixtures.fake_font(
        tables: {
          "maxp" => Wave19Fixtures.maxp(3),
          "cmap" => Wave19Fixtures.cmap(0x41 => 1),
        },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
      expect(issues.first.message).to include(
        "could not be reached by codepoint or substitution rules",
      )
      expect(issues.first.message).to include("* glyph2")
      expect(issues.first.message).not_to include("* glyph1")
    end
  end

  describe Fontisan::Audit::Checks::ArabicHighHamzaCheck do
    it ".code returns :arabic_high_hamza" do
      expect(described_class.code).to eq(:arabic_high_hamza)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "passes when both hamzas have the same outline area" do
      square = Wave19Fixtures.cff_path(
        [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 100, 100],
        [:line_to, 0, 100]
      )
      font = Wave19Fixtures.cff_font(
        { 1 => square, 2 => square },
        mappings: { 0x0621 => 1, 0x0674 => 2 },
      )
      expect(described_class.call(font)).to be_empty
    end

    it "fails when the outlines differ in area" do
      big = Wave19Fixtures.cff_path(
        [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 100, 100],
        [:line_to, 0, 100]
      )
      small = Wave19Fixtures.cff_path(
        [:move_to, 0, 0], [:line_to, 10, 0], [:line_to, 10, 10],
        [:line_to, 0, 10]
      )
      font = Wave19Fixtures.cff_font(
        { 1 => big, 2 => small },
        mappings: { 0x0621 => 1, 0x0674 => 2 },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.message).to include("glyph outline area was detected")
    end

    it "fails when U+0674 is in the GDEF mark class" do
      square = Wave19Fixtures.cff_path(
        [:move_to, 0, 0], [:line_to, 100, 0], [:line_to, 100, 100],
        [:line_to, 0, 100]
      )
      font = Wave19Fixtures.cff_font(
        { 1 => square, 2 => square },
        mappings: { 0x0621 => 1, 0x0674 => 2 },
        data: { "GDEF" => Wave19Fixtures.gdef_mark_class([2]) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.message).to eq(
        "glyph2 is defined in GDEF as a mark (class 3).",
      )
    end
  end

  describe Fontisan::Audit::Checks::CaseMappingCheck do
    it ".code returns :case_mapping" do
      expect(described_class.code).to eq(:case_mapping)
    end

    it "passes on the fixture fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags a letter without its counterpart" do
      font = Wave19Fixtures.fake_font(
        tables: { "cmap" => Wave19Fixtures.cmap(0x41 => 1) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.message).to eq(
        "Missing case-swapping counterpart for U+0041",
      )
    end

    it "passes when both cases are mapped" do
      font = Wave19Fixtures.fake_font(
        tables: { "cmap" => Wave19Fixtures.cmap(0x41 => 1, 0x61 => 2) },
      )
      expect(described_class.call(font)).to be_empty
    end
  end

  describe Fontisan::Audit::Checks::DottedCircleCheck do
    it ".code returns :dotted_circle" do
      expect(described_class.code).to eq(:dotted_circle)
    end

    it "passes on fonts without nonspacing marks" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "warns when a font with marks lacks the dotted circle" do
      font = Wave19Fixtures.fake_font(
        tables: {
          "maxp" => Wave19Fixtures.maxp(2),
          "hhea" => Wave19Fixtures.hhea(number_of_h_metrics: 1),
          "hmtx" => Wave19Fixtures.hmtx([600, 0]),
          "cmap" => Wave19Fixtures.cmap(0x0301 => 1),
          "GSUB" => Wave19Fixtures.gsub_script("latn"),
        },
        data: { "GDEF" => Wave19Fixtures.gdef_mark_class([1]) },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
      expect(issues.first.message).to eq("No dotted circle glyph present")
    end

    it "fails when a complex-shaper font lacks the dotted circle" do
      font = Wave19Fixtures.fake_font(
        tables: {
          "maxp" => Wave19Fixtures.maxp(2),
          "hhea" => Wave19Fixtures.hhea(number_of_h_metrics: 1),
          "hmtx" => Wave19Fixtures.hmtx([600, 0]),
          "cmap" => Wave19Fixtures.cmap(0x0301 => 1),
        },
        data: {
          "GDEF" => Wave19Fixtures.gdef_mark_class([1]),
          "GSUB" => Wave19Fixtures.gsub_script("deva"),
        },
      )
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.message).to eq(
        "No dotted circle glyph present and font uses a complex shaper",
      )
    end
  end
end
