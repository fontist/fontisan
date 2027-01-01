# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Audit::Checks::StrictSpecCheck do
  let(:ttf_path) { fixture_path("fonttools/TestTTF.ttf") }
  let(:otf_path) { fixture_path("fonttools/TestOTF.otf") }
  let(:woff_path) { fixture_path("fonttools/TestWOFF.woff") }
  let(:woff2_path) { fixture_path("fonttools/TestWOFF2.woff2") }
  let(:ttc_path) { fixture_path("fonttools/TestTTC.ttc") }
  let(:base_ttf) { File.binread(ttf_path) }
  let(:source_sans_path) do
    font_fixture_path("SourceSans3", "SourceSans3-Regular.otf")
  end
  let(:source_sans) { File.binread(source_sans_path) }

  def directory_entries(bytes)
    count = bytes.byteslice(4, 2).unpack1("n")
    Array.new(count) do |index|
      position = 12 + (index * 16)
      tag, checksum, offset, length =
        bytes.byteslice(position, 16).unpack("a4NNN")
      { tag: tag, checksum: checksum, offset: offset, length: length,
        position: position }
    end
  end

  def entry(bytes, tag)
    directory_entries(bytes).find { |item| item[:tag] == tag.b }
  end

  def patch(bytes, position, value)
    bytes.dup.tap do |copy|
      copy[position, value.bytesize] = value.b
    end.b
  end

  def with_font(bytes, extension: ".ttf")
    Dir.mktmpdir("strict-spec") do |dir|
      path = File.join(dir, "crafted#{extension}")
      File.binwrite(path, bytes)
      yield path
    end
  end

  def issues_for(path)
    font = Fontisan::FontLoader.load(path)
    described_class.call(font)
  end

  def strict_issues_for(bytes, extension: ".ttf")
    with_font(bytes, extension: extension) { |path| issues_for(path) }
  end

  def locations(issues)
    issues.map(&:location)
  end

  describe ".code and registry" do
    it "uses :strict_spec as its code and category" do
      expect(described_class.code).to eq(:strict_spec)
      expect(Fontisan::Audit::CheckRegistry.check_for(:strict_spec))
        .to eq(described_class)
    end

    it "is the only check in the strict profile" do
      expect(Fontisan::Audit::CheckRegistry.for(:strict))
        .to eq([described_class])
    end
  end

  describe "the strict validation profile" do
    it "is loaded from YAML with the specified metadata and requirement" do
      profile = Fontisan::Validation::Runner.profile(:strict)
      expect(profile.name).to eq("strict")
      expect(profile.description).to eq(
        "Strict OpenType specification compliance checks independent of " \
        "reference quirks",
      )
      expect(profile.loading_mode).to eq("full")
      expect(profile.severity_threshold).to eq("warning")
      expect(profile.requirements.size).to eq(1)
      requirement = profile.requirements.first
      expect(requirement.id).to eq("strict_spec")
      expect(requirement.type).to eq("check")
      expect(requirement.check).to eq("strict_spec")
    end

    it "passes valid fonts through Fontisan.validate" do
      report = Fontisan.validate(ttf_path, profile: :strict)
      expect(report.profile).to eq("strict")
      expect(report.issues).to eq([])
      expect(report.status).to eq("valid")
      expect(report.checks_performed).to eq(["strict_spec"])
    end

    it "reports crafted spec violations through Fontisan.validate" do
      head = entry(base_ttf, "head")
      crafted = patch(base_ttf, head[:offset] + 8, [0x12345678].pack("N"))
      with_font(crafted) do |path|
        report = Fontisan.validate(path, profile: :strict)
        expect(report.status).to eq("invalid")
        expect(report.issues.map(&:category)).to all(eq("strict_spec"))
        expect(report.issues.map(&:location))
          .to include("checksum.head_adjustment")
      end
    end

    it "passes valid sfnt, WOFF, and WOFF2 corpus fonts" do
      [ttf_path, otf_path, woff_path, woff2_path, ttc_path].each do |path|
        expect(issues_for(path)).to eq([]), "unexpected issue(s) for #{path}"
      end
      expect(issues_for(source_sans_path)).to eq([])
    end
  end

  describe "directory rules" do
    it "reports unsorted table directory tags" do
      first = base_ttf.byteslice(12, 16)
      second = base_ttf.byteslice(28, 16)
      crafted = base_ttf.dup
      crafted[12, 16] = second
      crafted[28, 16] = first

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to eq(["directory.table_order"])
      expect(issues.first.severity).to eq("error")
      expect(issues.first.category).to eq("strict_spec")
    end

    it "reports tables out of file bounds" do
      dsig = entry(base_ttf, "DSIG")
      crafted = patch(base_ttf, dsig[:position] + 8, [999_999].pack("N"))

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to include("directory.out_of_bounds")
      expect(issues.find { |i| i.location == "directory.out_of_bounds" }.message)
        .to include("DSIG")
    end

    it "reports overlapping tables" do
      dsig = entry(base_ttf, "DSIG")
      head = entry(base_ttf, "head")
      crafted = patch(base_ttf, dsig[:position] + 8, [head[:offset]].pack("N"))

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to include("directory.overlap")
      expect(issues.find { |i| i.location == "directory.overlap" }.message)
        .to include("DSIG")
    end

    it "reports missing required tables for the sfnt flavour" do
      crafted = patch(base_ttf, 0, "OTTO")

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to include("directory.missing_table")
      expect(issues.find { |i| i.location == "directory.missing_table" }.message)
        .to include("CFF")
    end

    it "reports non-zero padding bytes as a warning" do
      head = entry(base_ttf, "head")
      padding_offset = head[:offset] + head[:length]
      crafted = patch(base_ttf, padding_offset, "\x01")

      issues = strict_issues_for(crafted)
      padding = issues.find { |i| i.location == "directory.nonzero_padding" }
      expect(padding).not_to be_nil
      expect(padding.severity).to eq("warning")
    end
  end

  describe "checksum rules" do
    it "reports a bad table directory checksum" do
      glyf = entry(base_ttf, "glyf")
      crafted = patch(base_ttf, glyf[:position] + 4, [0xDEADBEEF].pack("N"))

      issues = strict_issues_for(crafted)
      checksum = issues.find { |i| i.location == "checksum.table" }
      expect(checksum).not_to be_nil
      expect(checksum.severity).to eq("error")
      expect(checksum.message).to include("glyf")
    end

    it "reports a bad head.checkSumAdjustment" do
      head = entry(base_ttf, "head")
      crafted = patch(base_ttf, head[:offset] + 8, [0x12345678].pack("N"))

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to eq(["checksum.head_adjustment"])
      expect(issues.first.message).to include("checkSumAdjustment")
    end
  end

  describe "glyph-indexed rules" do
    it "reports non-monotonic loca offsets" do
      loca = entry(base_ttf, "loca")
      crafted = patch(base_ttf, loca[:offset] + 4, [1].pack("n"))

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to include("loca.non_monotonic")
      expect(issues.find { |i| i.location == "loca.non_monotonic" }.message)
        .to include("glyph index")
    end

    it "reports loca offsets beyond the glyf table" do
      loca = entry(base_ttf, "loca")
      crafted = patch(base_ttf, loca[:offset] + 12, [0xFFFF].pack("n"))

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to include("loca.out_of_bounds")
    end

    it "reports composite glyph component GIDs beyond numGlyphs" do
      loca = entry(base_ttf, "loca")
      glyf = entry(base_ttf, "glyf")
      loca_values = base_ttf.byteslice(loca[:offset], loca[:length]).unpack("n*")
      composite_start = loca_values[5] * 2
      component_gid = glyf[:offset] + composite_start + 10 + 2
      crafted = patch(base_ttf, component_gid, [0xFFFF].pack("n"))

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to include("glyf.composite_gid")
      expect(issues.find { |i| i.location == "glyf.composite_gid" }.message)
        .to include("65535")
    end

    it "reports cmap format 6 glyph IDs beyond numGlyphs" do
      cmap = entry(base_ttf, "cmap")
      glyph_offset = cmap[:offset] + 92 + 10
      crafted = patch(base_ttf, glyph_offset, [0xFFFF].pack("n"))

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to include("cmap.glyph_id")
      expect(issues.find { |i| i.location == "cmap.glyph_id" }.message)
        .to include("format 6")
    end

    it "reports cmap format 4 glyph IDs beyond numGlyphs" do
      cmap = entry(base_ttf, "cmap")
      delta_offset = cmap[:offset] + 68
      crafted = patch(base_ttf, delta_offset, [10].pack("n"))

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to include("cmap.glyph_id")
      expect(issues.find { |i| i.location == "cmap.glyph_id" }.message)
        .to include("format 4")
    end

    it "reports inconsistent hmtx metrics" do
      hhea = entry(base_ttf, "hhea")
      crafted = patch(base_ttf, hhea[:offset] + 34, [5].pack("n"))

      issues = strict_issues_for(crafted)
      expect(locations(issues)).to include("hmtx.metric_count")
      expect(issues.find { |i| i.location == "hmtx.metric_count" }.message)
        .to include("numberOfHMetrics")
    end

    it "reports malformed layout offsets" do
      gsub = entry(source_sans, "GSUB")
      crafted = patch(source_sans, gsub[:offset] + 4, [0xFFFF].pack("n"))

      issues = strict_issues_for(crafted, extension: ".otf")
      expect(locations(issues)).to include("layout.offset")
      layout = issues.find { |i| i.location == "layout.offset" }
      expect(layout.message).to include("GSUB")
      expect(layout.message).to include("ScriptList")
    end
  end

  describe "malformed table safety" do
    it "reports structured issues instead of raising on garbage layout tables" do
      gsub = entry(source_sans, "GSUB")
      garbage = "\xFF".b * gsub[:length]
      crafted = patch(source_sans, gsub[:offset], garbage)

      issues = strict_issues_for(crafted, extension: ".otf")
      expect(locations(issues)).to include("layout.offset")
      expect(issues.map(&:category)).to all(eq("strict_spec"))
      expect(issues.map(&:severity)).not_to include("fatal")
    end
  end

  describe "COLR rules" do
    def offset24(value)
      [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF].pack("C3")
    end

    # COLR v1: glyph 1 -> PaintGlyph(glyph_id) over PaintSolid(palette_index).
    def colr_v1_bytes(glyph_id:, palette_index:)
      header = [1, 0, 0, 0, 0, 34, 0, 0, 0, 0].pack("nnNNnN5")
      bgl = [1].pack("N") + [1].pack("n") + [10].pack("N")
      paint = [10].pack("C") + offset24(6) + [glyph_id].pack("n") +
        [2].pack("C") + [palette_index].pack("n") + [0x4000].pack("s>")
      header + bgl + paint
    end

    def cpal_bytes(num_entries: 2)
      records = Array.new(num_entries) { |i| [i * 30, 0, 0, 255].pack("C4") }
        .join
      [0, num_entries, 1, num_entries, 14].pack("nnnnN") +
        [0].pack("n") + records
    end

    def font_with_tables(extra)
      base = Fontisan::FontLoader.load(ttf_path).table_data.dup
      extra.each { |tag, bytes| base[tag] = bytes }
      Fontisan::FontWriter.write_font(base)
    end

    it "reports COLR glyph and palette references out of range" do
      bytes = font_with_tables(
        "COLR" => colr_v1_bytes(glyph_id: 9, palette_index: 3),
        "CPAL" => cpal_bytes(num_entries: 2),
      )
      issues = strict_issues_for(bytes)
      expect(locations(issues)).to include("colr.glyph_id",
                                           "colr.palette_index")
      messages = issues.map(&:message)
      expect(messages).to include(
        a_string_including("glyph 9 >= numGlyphs 6"),
        a_string_including("palette index 3 >= numPaletteEntries 2"),
      )
      expect(issues.select { |i| i.location.start_with?("colr.") }
        .map(&:category)).to all(eq("strict_spec"))
    end

    it "accepts COLR references that are in range" do
      bytes = font_with_tables(
        "COLR" => colr_v1_bytes(glyph_id: 5, palette_index: 1),
        "CPAL" => cpal_bytes(num_entries: 2),
      )
      issues = strict_issues_for(bytes)
      expect(locations(issues).grep(/\Acolr\./)).to be_empty
    end

    it "skips palette checks without a CPAL table" do
      bytes = font_with_tables(
        "COLR" => colr_v1_bytes(glyph_id: 9, palette_index: 3),
      )
      issues = strict_issues_for(bytes)
      expect(locations(issues)).to include("colr.glyph_id")
      expect(locations(issues)).not_to include("colr.palette_index")
    end
  end
end
