# frozen_string_literal: true

require "spec_helper"

RSpec.describe "fontspector parity wave 20" do
  let(:ttf) { Fontisan::FontLoader.load("spec/fixtures/fonttools/TestTTF.ttf") }
  let(:otf) { Fontisan::FontLoader.load("spec/fixtures/fonttools/TestOTF.otf") }
  let(:vf) do
    Fontisan::FontLoader.load(
      "spec/fixtures/fonts/MonaSansVF/MonaSansMonoVF[wght].ttf",
    )
  end

  def font_with(tables)
    Struct.new(:tables) do
      def has_table?(tag)
        tables.key?(tag)
      end

      def table(tag)
        tables[tag]
      end

      def table_data(tag = nil)
        tag.nil? ? tables : tables[tag]
      end
    end.new(tables)
  end

  def fake_name(records)
    recs = records.map do |name_id, value|
      Struct.new(:platform_id, :encoding_id, :language_id, :name_id, :string)
        .new(3, 1, 1033, name_id, value)
    end
    name = Struct.new(:name_records) do
      def decode_all_strings; end
    end
    name.new(recs)
  end

  def stat_bytes(axes:, values:)
    axes_bytes = axes.map do |tag, name_id, ordering|
      [tag].pack("a4") + [name_id, ordering].pack("nn")
    end.join
    values_at = 20 + axes_bytes.bytesize
    header = [1, 0, 8, axes.length, 20, values.length, values_at]
      .pack("nnnnNnN")
    offsets_at = values_at
    records_at = offsets_at + (values.length * 2)
    offsets = []
    cursor = records_at
    values.each do |bytes|
      offsets << (cursor - values_at)
      cursor += bytes.bytesize
    end
    header + ("\x00" * 2) + axes_bytes + offsets.pack("n*") + values.join
  end

  def stat_format1(axis_index:, name_id:, value:, flags: 0)
    [1, axis_index, flags, name_id, value * 65_536].pack("nnnnN")
  end

  def fvar_axis(tag, min, default, max, name_id = 256)
    Struct.new(:axis_tag, :min_value_raw, :max_value_raw,
               :default_value_raw, :axis_name_id)
      .new(tag, (min * 65_536).to_i, (max * 65_536).to_i,
           (default * 65_536).to_i, name_id)
  end

  def slnt_direction_font
    base = Fontisan::FontLoader.load(
      "spec/fixtures/fonts/MonaSansVF/MonaSansMonoVF[wght].ttf",
    )
    tables = base.table_data
    fvar = tables["fvar"].dup
    offset = fvar[4, 2].unpack1("n")
    fvar[offset, 4] = "slnt".b
    fvar[offset + 4, 4] = [200 * 65_536].pack("N")
    fvar[offset + 8, 4] = [900 * 65_536].pack("N")
    fvar[offset + 12, 4] = [900 * 65_536].pack("N")
    tables["fvar"] = fvar
    bytes = Fontisan::FontWriter.write_font(tables)
    font = nil
    Dir.mktmpdir("wave20-slnt") do |dir|
      path = File.join(dir, "slnt.ttf")
      File.binwrite(path, bytes)
      font = Fontisan::FontLoader.load(path)
    end
    font
  end

  describe Fontisan::Audit::Checks::OpentypeFsselectionCheck do
    it ".code returns :opentype/fsselection" do
      expect(described_class.code).to eq(:"opentype/fsselection")
    end

    it "passes the test fonts and a clean variable font" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
      expect(described_class.call(vf)).to eq([])
    end

    it "flags a Regular font with no fsSelection Regular bit" do
      os2 = Struct.new(:fs_selection, :us_weight_class).new(0x00, 400)
      head = Struct.new(:mac_style).new(0)
      font = font_with(
        "OS/2" => os2, "head" => head,
        "name" => ttf.table("name"), "post" => ttf.table("post")
      )
      issues = described_class.call(font)
      expect(issues.map(&:message)).to eq(
        ["fsSelection Regular flag false does not match font style Regular"],
      )
      expect(issues.first.severity).to eq("error")
      expect(issues.first.category).to eq("opentype/fsselection")
      expect(issues.first.location).to eq("OS/2.fsSelection")
    end

    it "reports fsSelection/macStyle mismatches" do
      os2 = Struct.new(:fs_selection, :us_weight_class).new(0x40, 400)
      head = Struct.new(:mac_style).new(0x0003)
      font = font_with(
        "OS/2" => os2, "head" => head,
        "name" => ttf.table("name"), "post" => ttf.table("post")
      )
      issues = described_class.call(font)
      expect(issues.map(&:message)).to eq([
                                            "fsSelection Bold flag false does not match macStyle true flag",
                                            "fsSelection Italic flag false does not match macStyle true flag",
                                          ])
    end
  end

  describe Fontisan::Audit::Checks::OpentypeItalicAngleCheck do
    it ".code returns :opentype/italic_angle" do
      expect(described_class.code).to eq(:"opentype/italic_angle")
    end

    it "passes the test fonts and a clean variable font" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
      expect(described_class.call(vf)).to eq([])
    end

    it "warns on a large angle and an upright non-zero angle" do
      post = Struct.new(:italic_angle).new(31.0)
      font = font_with("post" => post, "name" => ttf.table("name"))
      issues = described_class.call(font)
      expect(issues.map(&:severity)).to eq(%w[warning warning error])
      expect(issues[0].message).to include("is positive")
      expect(issues[1].message).to include("is very high")
      expect(issues[2].message).to eq(
        "Font is not italic, so post.italicAngle should equal to zero.",
      )
      expect(issues.map(&:location).uniq).to eq(["post.italicAngle"])
    end

    it "fails zero italic angle on an italic font" do
      name = fake_name([[1, "Test"], [2, "Italic"]])
      post = Struct.new(:italic_angle).new(0.0)
      font = font_with("post" => post, "name" => name)
      issues = described_class.call(font)
      expect(issues.map(&:message)).to eq(
        ["Font is italic, so post.italicAngle should be non-zero."],
      )
      expect(issues.first.severity).to eq("error")
    end
  end

  describe Fontisan::Audit::Checks::OpentypeMacStyleCheck do
    it ".code returns :opentype/mac_style" do
      expect(described_class.code).to eq(:"opentype/mac_style")
    end

    it "passes the test fonts and a clean variable font" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
      expect(described_class.call(vf)).to eq([])
    end

    it "flags macStyle bits that disagree with the style" do
      head = Struct.new(:mac_style).new(0x0003)
      font = font_with(
        "head" => head, "OS/2" => ttf.table("OS/2"),
        "name" => ttf.table("name"), "post" => ttf.table("post")
      )
      issues = described_class.call(font)
      expect(issues.map(&:message)).to eq([
                                            "macStyle bold flag true does not match font style Regular",
                                            "macStyle italic flag true does not match font style false",
                                          ])
      expect(issues.map(&:severity).uniq).to eq(["error"])
      expect(issues.first.location).to eq("head.macStyle")
    end
  end

  describe Fontisan::Audit::Checks::OpentypeSlantDirectionCheck do
    it ".code returns :opentype/slant_direction" do
      expect(described_class.code).to eq(:"opentype/slant_direction")
    end

    it "passes fonts without a slnt axis" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(vf)).to eq([])
    end

    it "flags upright H glyphs on a slnt axis" do
      issues = described_class.call(slnt_direction_font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.category).to eq("opentype/slant_direction")
      expect(issues.first.location).to eq("fvar.axes.slnt")
      expect(issues.first.message).to include(
        "positive 'slnt' axis value",
      )
    end
  end

  describe Fontisan::Audit::Checks::AdobefontsStatStringsCheck do
    it ".code returns :adobefonts/STAT_strings" do
      expect(described_class.code).to eq(:"adobefonts/STAT_strings")
    end

    it "passes fonts without a STAT table or with clean strings" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
      expect(described_class.call(vf)).to eq([])
    end

    it "flags Italic names outside the ital and slnt axes" do
      bytes = stat_bytes(
        axes: [["wght", 256, 0], ["ital", 257, 1], ["slnt", 258, 2]],
        values: [
          stat_format1(axis_index: 0, name_id: 300, value: 400),
          stat_format1(axis_index: 1, name_id: 301, value: 1),
          stat_format1(axis_index: 2, name_id: 302, value: 0),
        ],
      )
      name = fake_name([
                         [300, "Italic Text"], [301, "Italic"], [302, "Italic Slant"]
                       ])
      font = font_with("STAT" => bytes, "name" => name)
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.location).to eq("STAT.axisValues")
      expect(issues.first.message).to include(": 300")
      expect(issues.first.message).not_to include("301")
      expect(issues.first.message).not_to include("302")
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsStatAxisregistryCheck do
    it ".code returns :googlefonts/STAT/axisregistry" do
      expect(described_class.code).to eq(:"googlefonts/STAT/axisregistry")
    end

    it "passes a clean variable font" do
      expect(described_class.call(vf)).to eq([])
    end

    it "fails when the STAT table is missing" do
      font = font_with("fvar" => true, "name" => fake_name([[256, "Weight"]]))
      issues = described_class.call(font)
      expect(issues.map(&:message)).to eq(["Font is missing STAT table."])
      expect(issues.first.severity).to eq("error")
    end

    it "reports bad coordinates and unknown fallback names in order" do
      bytes = stat_bytes(
        axes: [["wght", 256, 0]],
        values: [
          stat_format1(axis_index: 0, name_id: 300, value: 500),
          stat_format1(axis_index: 0, name_id: 301, value: 600),
          stat_format1(axis_index: 0, name_id: 302, value: 400),
        ],
      )
      name = fake_name([
                         [300, "Regular"], [301, "Banana"], [302, "Bold"]
                       ])
      font = font_with("fvar" => true, "STAT" => bytes, "name" => name)
      issues = described_class.call(font)
      expect(issues.map(&:severity)).to eq(%w[error error error])
      expect(issues[0].message).to eq(
        "Axis Value for 'wght':'Regular' is expected to be '400' " \
        "but this font has '500'.",
      )
      expect(issues[1].message).to include(
        "On the font variation axis 'wght', the name 'Banana' is not " \
        "among the expected ones (Thin, ExtraLight, Light, Regular, " \
        "Medium, SemiBold, Bold, ExtraBold, Black) according to the " \
        "Google Fonts Axis Registry.",
      )
      expect(issues[2].message).to eq(
        "Axis Value for 'wght':'Bold' is expected to be '700' " \
        "but this font has '400'.",
      )
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsStatCompulsoryAxisValuesCheck do
    it ".code returns :googlefonts/STAT/compulsory_axis_values" do
      expect(described_class.code).to eq(
        :"googlefonts/STAT/compulsory_axis_values",
      )
    end

    it "passes a clean variable font" do
      expect(described_class.call(vf)).to eq([])
    end

    it "fails with a value table on a font with non-compulsory values" do
      fixture = Fontisan::FontLoader.load(
        "spec/fixtures/fonts/MonaSansVF/MonaSansVF[wght,opsz].ttf",
      )
      issues = described_class.call(fixture)
      expect(issues).not_to be_empty
      expect(issues.map(&:category).uniq).to eq(
        ["googlefonts/STAT/compulsory_axis_values"],
      )
      expect(issues.map(&:severity).uniq).to eq(["error"])
      bad = issues.find do |issue|
        issue.message.include?("Compulsory STAT Axis Values are incorrect")
      end
      expect(bad).not_to be_nil
      expect(bad.message).to include("| Current Value |")
      expect(bad.location).to eq("STAT.axisValues")
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsMetadataValidNameid25Check do
    it ".code returns :googlefonts/metadata/valid_nameid25" do
      expect(described_class.code).to eq(
        :"googlefonts/metadata/valid_nameid25",
      )
    end

    it "passes non-italic and clean italic variable fonts" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(vf)).to eq([])
      fvar = Struct.new(:axes).new([
                                     Struct.new(:axis_tag, :default_value).new("wght", 400.0),
                                   ])
      os2 = Struct.new(:fs_selection, :us_weight_class).new(0x0001, 400)
      name = fake_name([[25, "CleanSansItalic"]])
      font = font_with("fvar" => fvar, "OS/2" => os2, "name" => name)
      expect(described_class.call(font)).to eq([])
    end

    it "flags missing Italic suffix and spaces in name ID 25" do
      fvar = Struct.new(:axes).new([
                                     Struct.new(:axis_tag, :default_value).new("wght", 400.0),
                                   ])
      os2 = Struct.new(:fs_selection, :us_weight_class).new(0x0001, 400)
      name = fake_name([[25, "Bad Name"]])
      font = font_with("fvar" => fvar, "OS/2" => os2, "name" => name)
      issues = described_class.call(font)
      expect(issues.map(&:message)).to eq([
                                            "Name ID 25 must end with \"Italic\" for Italic fonts.",
                                            "Name ID 25 must not contain spaces.",
                                          ])
      expect(issues.map(&:severity).uniq).to eq(["error"])
      expect(issues.first.location).to eq("name.nameID.25")
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsFvarInstancesCheck do
    it ".code returns :googlefonts/fvar_instances" do
      expect(described_class.code).to eq(:"googlefonts/fvar_instances")
    end

    it "passes fonts without fvar and a clean variable font" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(vf)).to eq([])
    end

    it "skips variable fonts with a MORF axis" do
      fvar = Struct.new(:axes, :instances).new([fvar_axis("MORF", 0, 0, 100)], [])
      font = font_with("fvar" => fvar, "name" => fake_name([[1, "Test"]]))
      expect(described_class.call(font)).to eq([])
    end

    it "fails when expected instances are missing" do
      fvar = Struct.new(:axes, :instances).new(
        [fvar_axis("wght", 100, 400, 900)],
        [{ name_id: 300, coordinates: [700.0] }],
      )
      name = fake_name([
                         [1, "Test"], [2, "Regular"], [16, "Test"], [17, "Regular"],
                         [300, "Bold"]
                       ])
      font = font_with("fvar" => fvar, "name" => name)
      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.location).to eq("fvar.instances")
      expect(issues.first.message).to include("fvar instances are incorrect")
      expect(issues.first.message).to include("- Add missing instances")
      expect(issues.first.message).to match(/\| Name\s+\| current\s+\| expected \|/)
      expect(issues.first.message).to include("SemiBold")
      expect(issues.first.message).to include("| Bold")
    end
  end

  describe Fontisan::Audit::Checks::GooglefontsWeightclassCheck do
    it ".code returns :googlefonts/weightclass" do
      expect(described_class.code).to eq(:"googlefonts/weightclass")
    end

    it "passes the test fonts and a clean variable font" do
      expect(described_class.call(ttf)).to eq([])
      expect(described_class.call(otf)).to eq([])
      expect(described_class.call(vf)).to eq([])
    end

    it "flags a Thin TrueType font with the wrong weight class" do
      os2 = Struct.new(:us_weight_class, :fs_selection).new(400, 0x40)
      name = fake_name([[1, "Test"], [2, "Thin"]])
      font = font_with("OS/2" => os2, "name" => name, "glyf" => true)
      issues = described_class.call(font)
      expect(issues.map(&:message)).to eq([
                                            "Best SubFamily name is 'Thin'. Expected OS/2 usWeightClass " \
                                            "is 100, got 400.",
                                          ])
      expect(issues.first.severity).to eq("error")
      expect(issues.first.location).to eq("OS/2.usWeightClass")
    end

    it "flags a variable font whose weight class differs from its name" do
      os2 = Struct.new(:us_weight_class, :fs_selection).new(200, 0x40)
      fvar = Struct.new(:axes).new([fvar_axis("wght", 100, 400, 900)])
      name = fake_name([[1, "Test"], [2, "Regular"]])
      font = font_with(
        "OS/2" => os2, "fvar" => fvar, "name" => name, "glyf" => true,
      )
      issues = described_class.call(font)
      expect(issues.map(&:message)).to eq([
                                            "Best SubFamily name is 'Regular'. Expected OS/2 usWeightClass " \
                                            "is 400, got 200.",
                                          ])
    end
  end
end
