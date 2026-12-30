# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Audit Fontspector parity checks (wave 1)" do
  let(:font_path) { "spec/fixtures/fonttools/TestTTF.ttf" }
  let(:otf_path) { "spec/fixtures/fonttools/TestOTF.otf" }
  let(:ttf) { Fontisan::FontLoader.load(font_path) }
  let(:otf) { Fontisan::FontLoader.load(otf_path) }

  describe Fontisan::Audit::Checks::SfntVersionCheck do
    it ".code returns :sfnt_version" do
      expect(described_class.code).to eq(:sfnt_version)
    end

    it "passes on real TrueType and CFF fonts" do
      expect(described_class.call(ttf)).to be_empty
      expect(described_class.call(otf)).to be_empty
    end

    it "flags a TrueType-outline font with a non-0x00010000 sfntVersion" do
      header = Struct.new(:sfnt_version).new(0x4F54544F)
      font = Struct.new(:header) do
        def has_table?(tag)
          tag == "glyf"
        end
      end.new(header)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
      expect(issues.first.category).to eq("sfnt_version")
    end
  end

  describe Fontisan::Audit::Checks::UnwantedTablesCheck do
    it ".code returns :unwanted_tables" do
      expect(described_class.code).to eq(:unwanted_tables)
    end

    it "flags an unwanted table by tag" do
      font = Struct.new(:tags) do
        def has_table?(tag)
          tags.include?(tag)
        end
      end.new(["head", "FFTM"])

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include("FFTM")
      expect(issues.first.severity).to eq("error")
    end
  end

  describe Fontisan::Audit::Checks::UnwantedAatTablesCheck do
    it ".code returns :unwanted_aat_tables" do
      expect(described_class.code).to eq(:unwanted_aat_tables)
    end

    it "flags an AAT table by tag" do
      font = Struct.new(:tags) do
        def has_table?(tag)
          tags.include?(tag)
        end
      end.new(["head", "morx"])

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include("morx")
      expect(issues.first.severity).to eq("error")
    end
  end

  describe Fontisan::Audit::Checks::LinegapsCheck do
    it ".code returns :linegaps" do
      expect(described_class.code).to eq(:linegaps)
    end

    it "warns on non-zero hhea and OS/2 line gaps" do
      os2 = Struct.new(:s_typo_line_gap).new(250)
      hhea = Struct.new(:line_gap).new(100)
      font = Struct.new(:tables) do
        def has_table?(tag)
          %w[OS/2 hhea].include?(tag)
        end

        def table(tag)
          tables[tag]
        end
      end.new({ "OS/2" => os2, "hhea" => hhea })

      issues = described_class.call(font)
      expect(issues.size).to eq(2)
      expect(issues.map(&:severity).uniq).to eq(["warning"])
    end
  end

  describe Fontisan::Audit::Checks::Os2MetricsMatchHheaCheck do
    it ".code returns :os2_metrics_match_hhea" do
      expect(described_class.code).to eq(:os2_metrics_match_hhea)
    end

    it "flags mismatched ascender/descender/lineGap" do
      os2 = Struct.new(:s_typo_ascender, :s_typo_descender,
                       :s_typo_line_gap).new(800, -200, 0)
      hhea = Struct.new(:ascent, :descent, :line_gap).new(900, -100, 0)
      font = Struct.new(:tables) do
        def has_table?(tag)
          %w[OS/2 hhea].include?(tag)
        end

        def table(tag)
          tables[tag]
        end
      end.new({ "OS/2" => os2, "hhea" => hhea })

      issues = described_class.call(font)
      expect(issues.size).to eq(2)
      expect(issues.map(&:severity).uniq).to eq(["error"])
    end

    it "returns an Array of Issues on a real font" do
      issues = described_class.call(ttf)
      expect(issues).to be_an(Array)
      issues.each do |i|
        expect(i).to be_a(Fontisan::Models::ValidationReport::Issue)
        expect(i.category).to eq("os2_metrics_match_hhea")
      end
    end
  end

  describe Fontisan::Audit::Checks::IntegerPpemIfHintedCheck do
    it ".code returns :integer_ppem_if_hinted" do
      expect(described_class.code).to eq(:integer_ppem_if_hinted)
    end

    it "is empty for a font without an fpgm table" do
      font = Struct.new(:tags) do
        def has_table?(tag)
          tags.include?(tag)
        end
      end.new(["head"])

      expect(described_class.call(font)).to be_empty
    end
  end

  describe Fontisan::Audit::Checks::WhitespaceGlyphsCheck do
    it ".code returns :whitespace_glyphs" do
      expect(described_class.code).to eq(:whitespace_glyphs)
    end

    it "flags missing SPACE and NBSP mappings" do
      cmap = Struct.new(:unicode_mappings).new({ 0x41 => 1 })
      font = Struct.new(:cmap) do
        def table(tag)
          cmap if tag == "cmap"
        end
      end.new(cmap)

      issues = described_class.call(font)
      expect(issues.size).to eq(2)
      expect(issues.map(&:category).uniq).to eq(["whitespace_glyphs"])
    end
  end

  describe Fontisan::Audit::Checks::WhitespaceWidthsCheck do
    it ".code returns :whitespace_widths" do
      expect(described_class.code).to eq(:whitespace_widths)
    end

    it "returns an Array of Issues on a real font" do
      issues = described_class.call(ttf)
      expect(issues).to be_an(Array)
      expect(issues).to all(be_a(Fontisan::Models::ValidationReport::Issue))
    end
  end

  describe Fontisan::Audit::Checks::DsigCheck do
    it ".code returns :dsig" do
      expect(described_class.code).to eq(:dsig)
    end

    it "returns an Array of Issues on a real font" do
      expect(described_class.call(ttf)).to be_an(Array)
    end
  end

  describe Fontisan::Audit::Checks::NoMacEntriesCheck do
    it ".code returns :no_mac_entries" do
      expect(described_class.code).to eq(:no_mac_entries)
    end

    it "flags Macintosh-platform name records" do
      records = [
        Struct.new(:platform_id, :name_id).new(1, 6),
        Struct.new(:platform_id, :name_id).new(3, 6),
      ]
      name = Struct.new(:name_records).new(records)
      font = Struct.new(:name_table) do
        def has_table?(tag)
          tag == "name"
        end

        def table(tag)
          name_table if tag == "name"
        end
      end.new(name)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include("name ID 6")
    end
  end

  describe Fontisan::Audit::Checks::ControlCharsCheck do
    it ".code returns :control_chars" do
      expect(described_class.code).to eq(:control_chars)
    end

    it "flags a mapped control character except CR" do
      cmap = Struct.new(:unicode_mappings).new({ 0x01 => 3, 0x0D => 4 })
      font = Struct.new(:cmap) do
        def table(tag)
          cmap if tag == "cmap"
        end
      end.new(cmap)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include("U+0001")
    end
  end

  describe Fontisan::Audit::Checks::NameTrailingSpacesCheck do
    it ".code returns :name/trailing_spaces" do
      expect(described_class.code).to eq(:"name/trailing_spaces")
    end
  end

  describe Fontisan::Audit::Checks::NameNoCopyrightOnDescriptionCheck do
    it ".code returns :name/no_copyright_on_description" do
      expect(described_class.code).to eq(:"name/no_copyright_on_description")
    end
  end

  describe Fontisan::Audit::Checks::SmartDropoutCheck do
    it ".code returns :smart_dropout" do
      expect(described_class.code).to eq(:smart_dropout)
    end

    it "flags a prep table without the smart-dropout instructions" do
      font = Struct.new(:tables) do
        def has_table?(tag)
          %w[glyf prep].include?(tag)
        end

        def table_data(tag)
          tables[tag]
        end
      end.new({ "prep" => "\x00\x01".b })

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
    end
  end

  describe Fontisan::Audit::Checks::NameCharRestrictionsCheck do
    it ".code returns :name/char_restrictions" do
      expect(described_class.code).to eq(:"name/char_restrictions")
    end

    it "flags a PostScript name with a disallowed character" do
      record = Struct.new(:name_id, :string).new(6, "Bad/Name")
      name = Struct.new(:name_records) do
        def decode_all_strings; end
      end.new([record])
      font = Struct.new(:name_table) do
        def has_table?(tag)
          tag == "name"
        end

        def table(tag)
          name_table if tag == "name"
        end
      end.new(name)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include("disallowed characters")
    end
  end

  describe Fontisan::Audit::Checks::NameFamilyAndStyleMaxLengthCheck do
    it ".code returns :name/family_and_style_max_length" do
      expect(described_class.code).to eq(:"name/family_and_style_max_length")
    end

    it "flags a full name over 32 characters after stripping RIBBI" do
      record = Struct.new(:name_id, :platform_id, :encoding_id, :language_id,
                          :string).new(4, 3, 1, 0x409, "A" * 33)
      name = Struct.new(:name_records) do
        def decode_all_strings; end
      end.new([record])
      font = Struct.new(:name_table) do
        def has_table?(tag)
          tag == "name"
        end

        def table(tag)
          name_table if tag == "name"
        end
      end.new(name)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
    end
  end

  describe Fontisan::Audit::Checks::MandatoryAvarTableCheck do
    it ".code returns :mandatory_avar_table" do
      expect(described_class.code).to eq(:mandatory_avar_table)
    end

    it "warns when a variable font has no avar table" do
      font = Struct.new(:tags) do
        def has_table?(tag)
          tags.include?(tag)
        end
      end.new(["fvar"])

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
    end
  end

  describe Fontisan::Audit::Checks::VarfontUnsupportedAxesCheck do
    it ".code returns :varfont/unsupported_axes" do
      expect(described_class.code).to eq(:"varfont/unsupported_axes")
    end

    it "flags an ital axis" do
      axis = Struct.new(:axis_tag).new("ital")
      fvar = Struct.new(:axes).new([axis])
      font = Struct.new(:fvar) do
        def has_table?(tag)
          tag == "fvar"
        end

        def table(tag)
          fvar if tag == "fvar"
        end
      end.new(fvar)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
    end
  end

  describe Fontisan::Audit::Checks::FvarInstancePsNamesCheck do
    it ".code returns :fvar_instance_ps_names" do
      expect(described_class.code).to eq(:fvar_instance_ps_names)
    end

    it "flags an instance without a PostScript name" do
      fvar = Struct.new(:instances).new([{ name_id: 260, postscript_name_id: nil }])
      font = Struct.new(:fvar) do
        def has_table?(tag)
          tag == "fvar"
        end

        def table(tag)
          fvar if tag == "fvar"
        end
      end.new(fvar)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
    end
  end

  describe Fontisan::Audit::Checks::FvarNameEntriesCheck do
    it ".code returns :fvar_name_entries" do
      expect(described_class.code).to eq(:fvar_name_entries)
    end

    it "flags an instance name ID missing from the name table" do
      axis = Struct.new(:axis_tag, :axis_name_id).new("wght", 256)
      fvar = Struct.new(:axes, :instances).new([axis], [{ name_id: 260, coordinates: [400.0] }])
      rec = Struct.new(:name_id).new(1)
      name = Struct.new(:name_records) do
        def english_name(_id)
          nil
        end
      end.new([rec])
      font = Struct.new(:tables) do
        def has_table?(tag)
          %w[fvar name].include?(tag)
        end

        def table(tag)
          tables[tag]
        end
      end.new({ "fvar" => fvar, "name" => name })

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include("nameID=260")
    end
  end

  describe Fontisan::Audit::Checks::SoftHyphenCheck do
    it ".code returns :soft_hyphen" do
      expect(described_class.code).to eq(:soft_hyphen)
    end

    it "warns when U+00AD is mapped" do
      cmap = Struct.new(:unicode_mappings).new({ 0x00AD => 5 })
      font = Struct.new(:cmap) do
        def table(tag)
          cmap if tag == "cmap"
        end
      end.new(cmap)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
    end
  end

  describe Fontisan::Audit::Checks::RupeeCheck do
    it ".code returns :rupee" do
      expect(described_class.code).to eq(:rupee)
    end

    it "fails for an Indic font without the rupee sign" do
      cmap = Struct.new(:unicode_mappings).new({ 0x0988 => 5 })
      font = Struct.new(:cmap) do
        def table(tag)
          cmap if tag == "cmap"
        end
      end.new(cmap)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
    end

    it "warns for a non-Indic font without the rupee sign" do
      cmap = Struct.new(:unicode_mappings).new({ 0x0041 => 5 })
      font = Struct.new(:cmap) do
        def table(tag)
          cmap if tag == "cmap"
        end
      end.new(cmap)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("warning")
    end
  end

  describe Fontisan::Audit::Checks::MathSignsWidthCheck do
    it ".code returns :math_signs_width" do
      expect(described_class.code).to eq(:math_signs_width)
    end

    it "returns an Array of Issues on a real font" do
      expect(described_class.call(ttf)).to be_an(Array)
    end
  end

  describe Fontisan::Audit::Checks::CmapFormat12Check do
    it ".code returns :cmap/format_12" do
      expect(described_class.code).to eq(:"cmap/format_12")
    end

    it "returns an Array of Issues on a real font" do
      expect(described_class.call(ttf)).to be_an(Array)
    end
  end

  describe Fontisan::Audit::Checks::NoVertAndVrt2Check do
    it ".code returns :no_vert_and_vrt2" do
      expect(described_class.code).to eq(:no_vert_and_vrt2)
    end

    it "flags a GSUB with both vert and vrt2 features" do
      gsub = Struct.new(:script_features).new({ "DFLT" => %w[vert vrt2] })
      font = Struct.new(:gsub) do
        def has_table?(tag)
          tag == "GSUB"
        end

        def table(tag)
          gsub if tag == "GSUB"
        end
      end.new(gsub)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
    end
  end

  describe Fontisan::Audit::Checks::ColrGlyphEntryWithNoLayersCheck do
    it ".code returns :colr_glyph_entry_with_no_layers" do
      expect(described_class.code).to eq(:colr_glyph_entry_with_no_layers)
    end

    it "flags a COLR base glyph record with zero layers" do
      rec = Struct.new(:glyph_id, :num_layers).new(42, 0)
      colr = Struct.new(:base_glyph_records).new([rec])
      font = Struct.new(:colr) do
        def has_table?(tag)
          tag == "COLR"
        end

        def table(tag)
          colr if tag == "COLR"
        end
      end.new(colr)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.message).to include("42")
    end
  end

  describe Fontisan::Audit::Checks::VarfontInstancesInOrderCheck do
    it ".code returns :varfont/instances_in_order" do
      expect(described_class.code).to eq(:"varfont/instances_in_order")
    end

    it "flags instances ordered by descending weight" do
      axis = Struct.new(:axis_tag).new("wght")
      instances = [{ coordinates: [700.0] }, { coordinates: [400.0] }]
      fvar = Struct.new(:axes, :instances).new([axis], instances)
      font = Struct.new(:fvar) do
        def has_table?(tag)
          tag == "fvar"
        end

        def table(tag)
          fvar if tag == "fvar"
        end
      end.new(fvar)

      issues = described_class.call(font)
      expect(issues.size).to eq(1)
      expect(issues.first.severity).to eq("error")
    end
  end

  describe Fontisan::Audit::Checks::RequiredTablesCheck do
    it ".code returns :required_tables" do
      expect(described_class.code).to eq(:required_tables)
    end

    it "reports missing required tables from the flavour" do
      font = Struct.new(:tags, :sfnt_version) do
        def has_table?(tag)
          tags.include?(tag)
        end

        def header
          Struct.new(:sfnt_version).new(sfnt_version)
        end
      end.new(%w[cmap head], 0x00010000)

      issues = described_class.call(font)
      expect(issues.any? { |i| i.severity == "error" && i.message.include?("missing") }).to be(true)
    end
  end

  describe Fontisan::Audit::Checks::NameItalicNamesCheck do
    it ".code returns :name/italic_names" do
      expect(described_class.code).to eq(:"name/italic_names")
    end
  end

  describe Fontisan::Audit::Checks::MandatoryGlyphsCheck do
    it ".code returns :mandatory_glyphs" do
      expect(described_class.code).to eq(:mandatory_glyphs)
    end

    it "returns an Array of Issues on a real font" do
      expect(described_class.call(ttf)).to be_an(Array)
    end
  end

  describe Fontisan::Audit::Checks::EmptyGlyphOnGid1ForColrV0Check do
    it ".code returns :empty_glyph_on_gid1_for_colrv0" do
      expect(described_class.code).to eq(:empty_glyph_on_gid1_for_colrv0)
    end

    it "skips a font without a COLR table" do
      expect(described_class.call(ttf)).to eq([])
    end
  end

  describe Fontisan::Audit::Checks::TypoascenderExceedsAgraveCheck do
    it ".code returns :typoascender_exceeds_Agrave" do
      expect(described_class.code).to eq(:typoascender_exceeds_Agrave)
    end

    it "returns an Array of Issues on a real font" do
      expect(described_class.call(ttf)).to be_an(Array)
    end
  end

  # Wave 9: layout-table checks (GSUB/GPOS feature records, langsys tags,
  # lookup types). The helpers build the smallest tables the checks read.
  describe "fontspector parity wave 9" do
    def feature_list_bytes(features)
      offset = 2 + (features.size * 6)
      records = +""
      tables = +""
      features.each do |tag, lookups|
        records << [tag].pack("a4") << [offset].pack("n")
        table = [0, lookups.size].pack("nn") + lookups.pack("n*")
        tables << table
        offset += table.bytesize
      end
      [features.size].pack("n") + records + tables
    end

    def script_list_bytes(langsys)
      records = +""
      scripts = +""
      base = 2 + (langsys.size * 6)
      langsys.each do |script_tag, langsys_tags|
        records << [script_tag].pack("a4") << [base].pack("n")
        script = [0, langsys_tags.size].pack("nn")
        langsys_tags.each { |t| script << [t].pack("a4") << [0].pack("n") }
        scripts << script
        base += script.bytesize
      end
      [langsys.size].pack("n") + records + scripts
    end

    def layout_table(klass, features: {}, langsys: {})
      script_bytes = langsys.empty? ? "" : script_list_bytes(langsys)
      feature_bytes = feature_list_bytes(features)
      script_offset = script_bytes.empty? ? 0 : 10
      feature_offset = 10 + script_bytes.bytesize
      header = [1, 0, script_offset, feature_offset, 0].pack("n5")
      klass.read(header + script_bytes + feature_bytes)
    end

    def gpos_with_lookup_type(lookup_type)
      header = [1, 0, 0, 0, 10].pack("n5")
      Fontisan::Tables::Gpos.read(
        header + [1, 4].pack("nn") + [lookup_type, 0, 0].pack("nnn"),
      )
    end

    def gpos_extension_lookup(inner_type)
      header = [1, 0, 0, 0, 10].pack("n5")
      lookup = [9, 0, 1, 8].pack("nnnn") + [1, inner_type, 0].pack("nnN")
      Fontisan::Tables::Gpos.read(header + [1, 4].pack("nn") + lookup)
    end

    def font_stub(tables)
      Struct.new(:tables) do
        def has_table?(tag)
          tables.key?(tag)
        end

        def table(tag)
          tables[tag]
        end
      end.new(tables)
    end

    describe Fontisan::Audit::Checks::Gpos7Check do
      it ".code returns :gpos7" do
        expect(described_class.code).to eq(:gpos7)
      end

      it "warns on a GPOS7 lookup" do
        gpos = gpos_with_lookup_type(7)
        issues = described_class.call(font_stub("GPOS" => gpos))
        expect(issues.size).to eq(1)
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message).to include("GPOS7 lookup")
      end

      it "warns on an Extension lookup whose inner type is 7" do
        gpos = gpos_extension_lookup(7)
        issues = described_class.call(font_stub("GPOS" => gpos))
        expect(issues.size).to eq(1)
      end

      it "passes on other lookup types and a font without GPOS" do
        gpos = gpos_with_lookup_type(2)
        expect(described_class.call(font_stub("GPOS" => gpos))).to eq([])
        expect(described_class.call(ttf)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::StylisticsetDescriptionCheck do
      it ".code returns :stylisticset_description" do
        expect(described_class.code).to eq(:stylisticset_description)
      end

      it "warns when a stylistic set has no feature parameters" do
        gsub = layout_table(Fontisan::Tables::Gsub, features: { "ss01" => [0] })
        issues = described_class.call(font_stub("GSUB" => gsub))
        expect(issues.size).to eq(1)
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message).to include("ss01")
      end

      it "returns an Array of Issues on a real font" do
        expect(described_class.call(ttf)).to be_an(Array)
      end
    end

    describe Fontisan::Audit::Checks::SmallcapsBeforeLigaturesCheck do
      it ".code returns :smallcaps_before_ligatures" do
        expect(described_class.code).to eq(:smallcaps_before_ligatures)
      end

      it "passes when smcp lookups precede liga lookups" do
        gsub = layout_table(Fontisan::Tables::Gsub,
                            features: { "smcp" => [0], "liga" => [5] })
        expect(described_class.call(font_stub("GSUB" => gsub))).to eq([])
      end

      it "fails when smcp lookups come after liga lookups" do
        gsub = layout_table(Fontisan::Tables::Gsub,
                            features: { "liga" => [0], "smcp" => [5] })
        issues = described_class.call(font_stub("GSUB" => gsub))
        expect(issues.size).to eq(1)
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("'smcp' lookups")
      end

      it "skips without smcp or liga" do
        gsub = layout_table(Fontisan::Tables::Gsub, features: { "liga" => [0] })
        expect(described_class.call(font_stub("GSUB" => gsub))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::CjkChwsFeatureCheck do
      let(:cjk_cmap) do
        Struct.new(:unicode_mappings).new(
          (0x4E00...(0x4E00 + 200)).to_h { |cp| [cp, cp - 0x4E00] },
        )
      end

      it ".code returns :cjk_chws_feature" do
        expect(described_class.code).to eq(:cjk_chws_feature)
      end

      it "warns on a CJK font missing chws and vchw" do
        gsub = layout_table(Fontisan::Tables::Gsub, features: { "liga" => [0] })
        issues = described_class.call(font_stub("cmap" => cjk_cmap, "GSUB" => gsub))
        expect(issues.map(&:message)).to eq(
          [
            "chws feature not found in font. Use chws_tool " \
            "(https://github.com/googlefonts/chws_tool) to add it.",
            "vchw feature not found in font. Use chws_tool " \
            "(https://github.com/googlefonts/chws_tool) to add it.",
          ],
        )
      end

      it "passes when the CJK font carries chws and vchw" do
        gsub = layout_table(Fontisan::Tables::Gsub,
                            features: { "chws" => [0], "vchw" => [0] })
        expect(described_class.call(font_stub("cmap" => cjk_cmap, "GSUB" => gsub))).to eq([])
      end

      it "skips a non-CJK font" do
        cmap = Struct.new(:unicode_mappings).new({ 0x61 => 1, 0x62 => 2 })
        expect(described_class.call(font_stub("cmap" => cmap))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::VttVoltDataCheck do
      it ".code returns :vtt_volt_data" do
        expect(described_class.code).to eq(:vtt_volt_data)
      end

      it "fails on zz* feature tags" do
        gsub = layout_table(Fontisan::Tables::Gsub, features: { "zz01" => [] })
        issues = described_class.call(font_stub("GSUB" => gsub))
        expect(issues.size).to eq(1)
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("* zz01")
      end

      it "fails on zz* language-system tags" do
        gsub = layout_table(Fontisan::Tables::Gsub,
                            features: { "liga" => [0] },
                            langsys: { "latn" => ["zz  "] })
        issues = described_class.call(font_stub("GSUB" => gsub))
        expect(issues.size).to eq(1)
        expect(issues.first.message).to include("* zz  ")
      end

      it "passes on a clean font" do
        gsub = layout_table(Fontisan::Tables::Gsub,
                            features: { "liga" => [0] },
                            langsys: { "latn" => ["ENG "] })
        expect(described_class.call(font_stub("GSUB" => gsub))).to eq([])
      end
    end
  end

  # Wave 10: gpos_kerning_info, cjk_not_enough_glyphs, unique_glyphnames,
  # name/repeating_characters.
  describe "fontspector parity wave 10" do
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

    def gpos_with_lookup_types(*types)
      base = 2 + (types.size * 2)
      offsets = []
      body = +""
      types.each do |type|
        offsets << (base + body.bytesize)
        body << [type, 0, 0].pack("nnn")
      end
      data = [types.size].pack("n") + offsets.pack("n*") + body
      Struct.new(:lookup_list_offset, :table_data).new(10, data)
    end

    describe Fontisan::Audit::Checks::GposKerningInfoCheck do
      it ".code returns :gpos_kerning_info" do
        expect(described_class.code).to eq(:gpos_kerning_info)
      end

      it "passes when GPOS has a PairPos lookup" do
        font = font_with("GPOS" => gpos_with_lookup_types(2))
        expect(described_class.call(font)).to eq([])
      end

      it "warns when GPOS has no kerning information" do
        font = font_with("GPOS" => gpos_with_lookup_types(1))
        issues = described_class.call(font)
        expect(issues.size).to eq(1)
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message).to include("lacks kerning")
      end

      it "skips a monospaced font" do
        post = Struct.new(:is_fixed_pitch).new(1)
        font = font_with("post" => post, "GPOS" => gpos_with_lookup_types(1))
        expect(described_class.call(font)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::CjkNotEnoughGlyphsCheck do
      let(:os2_cjk) do
        Struct.new(:ul_code_page_range1, :ul_unicode_range1, :ul_unicode_range2)
          .new(1 << 17, 0, 0)
      end

      def cmap_for(codepoints)
        Struct.new(:unicode_mappings).new(codepoints.to_h { |cp| [cp, cp] })
      end

      it ".code returns :cjk_not_enough_glyphs" do
        expect(described_class.code).to eq(:cjk_not_enough_glyphs)
      end

      it "warns on a CJK-claiming font with fewer than 150 CJK glyphs" do
        cmap = cmap_for([0x4E00, 0x4E01, 0x4E02])
        font = font_with("OS/2" => os2_cjk, "cmap" => cmap)
        issues = described_class.call(font)
        expect(issues.size).to eq(1)
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message).to include("There are only 3 CJK glyphs")
        expect(issues.first.message).to include("U+4E00")
      end

      it "passes when the font maps at least 150 CJK glyphs" do
        cmap = cmap_for((0x4E00...(0x4E00 + 150)).to_a)
        font = font_with("OS/2" => os2_cjk, "cmap" => cmap)
        expect(described_class.call(font)).to eq([])
      end

      it "skips a font not claiming to be CJK" do
        os2 = Struct.new(:ul_code_page_range1, :ul_unicode_range1, :ul_unicode_range2)
          .new(0, 0, 0)
        font = font_with("OS/2" => os2)
        expect(described_class.call(font)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::UniqueGlyphnamesCheck do
      it ".code returns :unique_glyphnames" do
        expect(described_class.code).to eq(:unique_glyphnames)
      end

      it "flags duplicate glyph names" do
        post = Struct.new(:glyph_names).new(%w[.notdef A B A])
        issues = described_class.call(font_with("post" => post))
        expect(issues.size).to eq(1)
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("* A")
      end

      it "passes with unique names and skips a post without names" do
        post = Struct.new(:glyph_names).new(%w[.notdef A B])
        expect(described_class.call(font_with("post" => post))).to eq([])
        empty = Struct.new(:glyph_names).new([])
        expect(described_class.call(font_with("post" => empty))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::NameRepeatingCharactersCheck do
      def name_with(string, name_id: 4)
        rec = Struct.new(:platform_id, :encoding_id, :language_id, :name_id, :string)
          .new(3, 1, 1033, name_id, string)
        name = Struct.new(:name_records) do
          def decode_all_strings; end
        end
        name.new([rec])
      end

      it ".code returns :name/repeating_characters" do
        expect(described_class.code).to eq(:"name/repeating_characters")
      end

      it "fails on repeated spaces" do
        issues = described_class.call(font_with("name" => name_with("foo  bar")))
        expect(issues.size).to eq(1)
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("repeated characters ` `")
      end

      it "warns on repeated hyphens, reports other repeats as info, passes letters" do
        warn_issues = described_class.call(font_with("name" => name_with("foo--bar")))
        expect(warn_issues.map(&:severity)).to eq(["warning"])
        info_issues = described_class.call(font_with("name" => name_with("a..b")))
        expect(info_issues.map(&:severity)).to eq(["info"])
        passed = described_class.call(font_with("name" => name_with("bookkeeper")))
        expect(passed).to eq([])
      end
    end
  end

  # Wave 11: opentype layout/tag, post, metrics and maxp checks.
  describe "fontspector parity wave 11" do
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

    def feature_list_bytes(features)
      offset = 2 + (features.size * 6)
      records = +""
      tables = +""
      features.each do |tag, lookups|
        records << [tag].pack("a4") << [offset].pack("n")
        table = [0, lookups.size].pack("nn") + lookups.pack("n*")
        tables << table
        offset += table.bytesize
      end
      [features.size].pack("n") + records + tables
    end

    def script_list_bytes(langsys)
      records = +""
      scripts = +""
      base = 2 + (langsys.size * 6)
      langsys.each do |script_tag, langsys_tags|
        records << [script_tag].pack("a4") << [base].pack("n")
        script = [0, langsys_tags.size].pack("nn")
        langsys_tags.each { |t| script << [t].pack("a4") << [0].pack("n") }
        scripts << script
        base += script.bytesize
      end
      [langsys.size].pack("n") + records + scripts
    end

    def layout_table(klass, features: {}, langsys: {})
      script_bytes = langsys.empty? ? "" : script_list_bytes(langsys)
      feature_bytes = feature_list_bytes(features)
      script_offset = script_bytes.empty? ? 0 : 10
      feature_offset = 10 + script_bytes.bytesize
      header = [1, 0, script_offset, feature_offset, 0].pack("n5")
      klass.read(header + script_bytes + feature_bytes)
    end

    describe Fontisan::Audit::Checks::OpentypeUnitsperemCheck do
      let(:head) { Struct.new(:units_per_em) }

      it ".code returns :'opentype/unitsperem'" do
        expect(described_class.code).to eq(:"opentype/unitsperem")
      end

      it "passes common values, warns on suboptimal, errors out of range" do
        expect(described_class.call(font_with("head" => head.new(1000)))).to eq([])
        expect(described_class.call(font_with("head" => head.new(2048)))).to eq([])
        warn_issues = described_class.call(font_with("head" => head.new(100)))
        expect(warn_issues.map(&:severity)).to eq(["warning"])
        expect(warn_issues.first.message).to include("But we got 100 instead.")
        err_issues = described_class.call(font_with("head" => head.new(0)))
        expect(err_issues.map(&:severity)).to eq(["error"])
        expect(err_issues.first.message).to include("0 is out of range")
      end
    end

    describe Fontisan::Audit::Checks::OpentypePostTableVersionCheck do
      let(:post) { Struct.new(:version_raw) }

      it ".code returns :'opentype/post_table_version'" do
        expect(described_class.code).to eq(:"opentype/post_table_version")
      end

      it "requires format 3 for CFF fonts" do
        cff = { "post" => post.new(0x0003_0000), "CFF " => true }
        expect(described_class.call(font_with(cff))).to eq([])
        issues = described_class.call(font_with("post" => post.new(0x0002_0000),
                                                "CFF " => true))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to eq("CFF fonts must contain post format 3 table.")
      end

      it "warns on format 3, errors on 2.5 and 4 for TrueType fonts" do
        ttf3 = described_class.call(font_with("post" => post.new(0x0003_0000)))
        expect(ttf3.map(&:severity)).to eq(["warning"])
        ttf25 = described_class.call(font_with("post" => post.new(0x0002_5000)))
        expect(ttf25.first.message).to include("Post format 2.5 was deprecated")
        ttf4 = described_class.call(font_with("post" => post.new(0x0004_0000)))
        expect(ttf4.first.message).to include("post format 4 tables are no longer")
        expect(described_class.call(font_with("post" => post.new(0x0002_0000)))).to eq([])
        expect(described_class.call(font_with({}))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeLayoutValidFeatureTagsCheck do
      it ".code returns :'opentype/layout_valid_feature_tags'" do
        expect(described_class.code).to eq(:"opentype/layout_valid_feature_tags")
      end

      it "accepts valid, stylistic-set and private uppercase tags" do
        gsub = layout_table(Fontisan::Tables::Gsub,
                            features: { "liga" => [0], "ss01" => [0],
                                        "cv12" => [0], "ABCD" => [0] })
        expect(described_class.call(font_with("GSUB" => gsub))).to eq([])
      end

      it "fails on invalid feature tags in GSUB and GPOS" do
        gsub = layout_table(Fontisan::Tables::Gsub, features: { "zz01" => [] })
        issues = described_class.call(font_with("GSUB" => gsub))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("zz01")
        gpos = layout_table(Fontisan::Tables::Gpos, features: { "abcd" => [] })
        gpos_issues = described_class.call(font_with("GPOS" => gpos))
        expect(gpos_issues.first.message).to include("abcd")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeLayoutValidScriptTagsCheck do
      it ".code returns :'opentype/layout_valid_script_tags'" do
        expect(described_class.code).to eq(:"opentype/layout_valid_script_tags")
      end

      it "accepts valid script tags and fails invalid ones" do
        valid = layout_table(Fontisan::Tables::Gsub, langsys: { "latn" => [] })
        expect(described_class.call(font_with("GSUB" => valid))).to eq([])
        invalid = layout_table(Fontisan::Tables::Gsub, langsys: { "badt" => [] })
        issues = described_class.call(font_with("GSUB" => invalid))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("badt")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeLayoutValidLanguageTagsCheck do
      it ".code returns :'opentype/layout_valid_language_tags'" do
        expect(described_class.code).to eq(:"opentype/layout_valid_language_tags")
      end

      it "accepts valid language tags and fails invalid ones" do
        valid = layout_table(Fontisan::Tables::Gsub,
                             langsys: { "latn" => ["ENG "] })
        expect(described_class.call(font_with("GSUB" => valid))).to eq([])
        invalid = layout_table(Fontisan::Tables::Gsub,
                               langsys: { "latn" => ["zzzz"] })
        issues = described_class.call(font_with("GSUB" => invalid))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("zzzz")
      end
    end

    describe Fontisan::Audit::Checks::OpentypePostscriptNameCheck do
      def name_with(records)
        recs = records.map do |name_id, string|
          Struct.new(:name_id, :string).new(name_id, string)
        end
        name = Struct.new(:name_records) do
          def decode_all_strings; end
        end
        name.new(recs)
      end

      it ".code returns :'opentype/postscript_name'" do
        expect(described_class.code).to eq(:"opentype/postscript_name")
      end

      it "accepts [A-Za-z0-9-] names and flags invalid characters" do
        ok = name_with([[6, "SourceSans-Bold"], [1, "bad name!"]])
        expect(described_class.call(font_with("name" => ok))).to eq([])
        bad = name_with([[6, "(bad) name"]])
        issues = described_class.call(font_with("name" => bad))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("'(bad) name' contains invalid")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeLocaMaxpNumGlyphsCheck do
      let(:head) { Struct.new(:index_to_loc_format) }
      let(:maxp) { Struct.new(:num_glyphs) }

      it ".code returns :'opentype/loca/maxp_num_glyphs'" do
        expect(described_class.code).to eq(:"opentype/loca/maxp_num_glyphs")
      end

      it "checks the loca entry count against maxp numGlyphs" do
        short_ok = font_with("loca" => "\0" * 6, "head" => head.new(0),
                             "maxp" => maxp.new(2))
        expect(described_class.call(short_ok)).to eq([])
        long_ok = font_with("loca" => "\0" * 8, "head" => head.new(1),
                            "maxp" => maxp.new(1))
        expect(described_class.call(long_ok)).to eq([])
        short_bad = font_with("loca" => "\0" * 4, "head" => head.new(0),
                              "maxp" => maxp.new(2))
        issues = described_class.call(short_bad)
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("Corrupt \"loca\" table")
        expect(described_class.call(font_with("maxp" => maxp.new(2)))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeMaxadvancewidthCheck do
      let(:hhea) do
        Struct.new(:advance_width_max, :number_of_h_metrics)
      end
      let(:maxp) { Struct.new(:num_glyphs) }

      def hmtx_with(widths)
        data = widths.map { |w| [w, 0].pack("ns>") }.join
        Fontisan::Tables::Hmtx.read(data.b)
      end

      it ".code returns :'opentype/maxadvancewidth'" do
        expect(described_class.code).to eq(:"opentype/maxadvancewidth")
      end

      it "flags a mismatch and passes a matching max" do
        font = font_with("hhea" => hhea.new(1000, 2), "maxp" => maxp.new(2),
                         "hmtx" => hmtx_with([1000, 500]))
        expect(described_class.call(font)).to eq([])
        mismatch = font_with("hhea" => hhea.new(999, 2), "maxp" => maxp.new(2),
                             "hmtx" => hmtx_with([1000, 500]))
        issues = described_class.call(mismatch)
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to eq("AdvanceWidthMax mismatch: expected 1000 from hmtx; got 999 for hhea")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeMaxpVersionCheck do
      let(:maxp) { Struct.new(:version_raw) }

      it ".code returns :'opentype/maxp_version'" do
        expect(described_class.code).to eq(:"opentype/maxp_version")
      end

      it "requires 1.0 for glyf fonts and 0.5 otherwise" do
        expect(described_class.call(font_with("maxp" => maxp.new(0x0001_0000),
                                              "glyf" => true))).to eq([])
        expect(described_class.call(font_with("maxp" => maxp.new(0x0000_5000)))).to eq([])
        bad_ttf = described_class.call(font_with("maxp" => maxp.new(0x0000_5000),
                                                 "glyf" => true))
        expect(bad_ttf.first.message).to include("should be 0.5 for CFF outlines")
        bad_cff = described_class.call(font_with("maxp" => maxp.new(0x0001_0000)))
        expect(bad_cff.first.message).to include("should be 1.0 for TrueType outlines")
      end
    end
  end

  # Wave 12: opentype name/fvar/metrics checks.
  describe "fontspector parity wave 12" do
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

    def name_table(records)
      recs = records.map do |name_id, string|
        Struct.new(:platform_id, :encoding_id, :language_id, :name_id, :string)
          .new(3, 1, 1033, name_id, string)
      end
      name = Struct.new(:name_records) do
        def decode_all_strings; end

        def english_name(_name_id)
          nil
        end
      end
      name.new(recs)
    end

    def axis(tag, min, default, max, name_id = 256)
      Struct.new(:axis_tag, :min_value, :default_value, :max_value, :axis_name_id)
        .new(tag, min, default, max, name_id)
    end

    def fvar_table(axes, instances = [])
      Struct.new(:axes, :instances).new(axes, instances)
    end

    describe Fontisan::Audit::Checks::OpentypeNameEmptyRecordsCheck do
      it ".code returns :'opentype/name/empty_records'" do
        expect(described_class.code).to eq(:"opentype/name/empty_records")
      end

      it "flags empty supported records and skips unsupported ones" do
        name = name_table([[1, ""], [3, "OK"]])
        issues = described_class.call(font_with("name" => name))
        expect(issues.size).to eq(1)
        expect(issues.first.message).to include("Empty name record found for name ID=1")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeNamePostscriptNameConsistencyCheck do
      it ".code returns :'opentype/name/postscript_name_consistency'" do
        expect(described_class.code).to eq(:"opentype/name/postscript_name_consistency")
      end

      it "fails on inconsistent name ID 6 values" do
        name = name_table([[6, "Foo"], [6, "Bar"]])
        issues = described_class.call(font_with("name" => name))
        expect(issues.first.message).to include("More than one entry found")
        expect(described_class.call(font_with("name" => name_table([[6, "Foo"]])))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeNameMatchFamilynameFullfontCheck do
      it ".code returns :'opentype/name/match_familyname_fullfont'" do
        expect(described_class.code).to eq(:"opentype/name/match_familyname_fullfont")
      end

      it "requires the full name to start with the family name" do
        ok = name_table([[4, "Foo Bold"], [1, "Foo"]])
        expect(described_class.call(font_with("name" => ok))).to eq([])
        bad = name_table([[4, "Bar Bold"], [1, "Foo"]])
        issues = described_class.call(font_with("name" => bad))
        expect(issues.first.message).to include("does not start with the family name 'Foo'")
        missing = described_class.call(font_with("name" => name_table([[1, "Foo"]])))
        expect(missing.first.message).to eq("Font is missing a Full Name entry")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeFsselectionWwsCheck do
      it ".code returns :'opentype/fsselection_wws'" do
        expect(described_class.code).to eq(:"opentype/fsselection_wws")
      end

      it "warns when the WWS bit disagrees with name IDs 21/22" do
        os2 = Struct.new(:fs_selection).new(0)
        issues = described_class.call(font_with("OS/2" => os2))
        expect(issues.first.message).to include("WWS bit is not set")
        names = name_table([[21, "Foo WWS"]])
        expect(described_class.call(font_with("OS/2" => os2, "name" => names))).to eq([])
        set = Struct.new(:fs_selection).new(0x0100)
        expect(described_class.call(font_with("OS/2" => set))).to eq([])
        both = described_class.call(font_with("OS/2" => set, "name" => names))
        expect(both.first.message).to include("WWS bit is set")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeWeightClassFvarCheck do
      it ".code returns :'opentype/weight_class_fvar'" do
        expect(described_class.code).to eq(:"opentype/weight_class_fvar")
      end

      it "flags a usWeightClass that differs from the wght default" do
        fvar = fvar_table([axis("wght", 100.0, 400.0, 900.0)])
        os2 = Struct.new(:us_weight_class).new(400)
        expect(described_class.call(font_with("fvar" => fvar, "OS/2" => os2))).to eq([])
        bad = Struct.new(:us_weight_class).new(300)
        issues = described_class.call(font_with("fvar" => fvar, "OS/2" => bad))
        expect(issues.first.message).to eq("OS/2 usWeightClass is 300, but fvar default is 400")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeCodePagesCheck do
      it ".code returns :'opentype/code_pages'" do
        expect(described_class.code).to eq(:"opentype/code_pages")
      end

      it "fails when no code page bits are set" do
        os2 = Struct.new(:ul_code_page_range1, :ul_code_page_range2).new(0, 0)
        issues = described_class.call(font_with("OS/2" => os2))
        expect(issues.first.message).to include("No code pages defined")
        ok = Struct.new(:ul_code_page_range1, :ul_code_page_range2).new(1, 0)
        expect(described_class.call(font_with("OS/2" => ok))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeVarfontSameSizeInstanceRecordsCheck do
      it ".code returns :'opentype/varfont/same_size_instance_records'" do
        expect(described_class.code)
          .to eq(:"opentype/varfont/same_size_instance_records")
      end

      it "fails when instance records mix with and without a postScriptNameID" do
        instances = [{ postscript_name_id: 1 }, { postscript_name_id: nil }]
        fvar = fvar_table([], instances)
        issues = described_class.call(font_with("fvar" => fvar))
        expect(issues.first.message).to eq("Instance records don't all have the same size.")
        same = [{ postscript_name_id: nil }, { postscript_name_id: nil }]
        expect(described_class.call(font_with("fvar" => fvar_table([], same)))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeFvarValidRangeCheck do
      it ".code returns :'opentype/fvar/valid_range'" do
        expect(described_class.code).to eq(:"opentype/fvar/valid_range")
      end

      it "flags degenerate and out-of-range axes" do
        ok = fvar_table([axis("wght", 100.0, 400.0, 900.0)])
        expect(described_class.call(font_with("fvar" => ok))).to eq([])
        degenerate = fvar_table([axis("wght", 400.0, 400.0, 400.0)])
        issues = described_class.call(font_with("fvar" => degenerate))
        expect(issues.first.message).to include("has maxValue (400) <= minValue (400)")
        outside = fvar_table([axis("wght", 100.0, 900.0, 800.0)])
        issues = described_class.call(font_with("fvar" => outside))
        expect(issues.map(&:message).join).to include("outside the range [100, 800]")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeFvarRegisteredAxisTagsCheck do
      it ".code returns :'opentype/fvar/registered_axis_tags'" do
        expect(described_class.code).to eq(:"opentype/fvar/registered_axis_tags")
      end

      it "flags misnamed registered tags and bad unregistered tags" do
        fvar = fvar_table([axis("wght", 100.0, 400.0, 900.0, 256)])
        issues = described_class.call(font_with("fvar" => fvar))
        expect(issues.first.message).to include("missing in the name table")
        ok_names = name_table([[256, "Weight"]])
        expect(described_class.call(font_with("fvar" => fvar, "name" => ok_names))).to eq([])
        lower = fvar_table([axis("wght", 100.0, 400.0, 900.0, 256)])
        bad = name_table([[256, "weight"]])
        issues = described_class.call(font_with("fvar" => lower, "name" => bad))
        expect(issues.first.severity).to eq("warning")
        unreg = fvar_table([axis("abcd", 0.0, 0.0, 1.0)])
        issues = described_class.call(font_with("fvar" => unreg))
        expect(issues.first.message).to include("not in uppercase")
        info = described_class.call(font_with("fvar" => fvar_table([axis("ABCD", 0.0, 0.0, 1.0)])))
        expect(info.first.severity).to eq("info")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeCaretSlopeCheck do
      it ".code returns :'opentype/caret_slope'" do
        expect(described_class.code).to eq(:"opentype/caret_slope")
      end

      it "errors on zero rise and warns on a slope mismatch" do
        post = Struct.new(:italic_angle).new(-12.0)
        head = Struct.new(:units_per_em).new(1000)
        zero = Struct.new(:caret_slope_run, :caret_slope_rise).new(0, 0)
        issues = described_class.call(font_with("post" => post, "head" => head,
                                                "hhea" => zero))
        expect(issues.first.message).to include("must not be zero")
        mismatched = Struct.new(:caret_slope_run, :caret_slope_rise).new(100, 1000)
        issues = described_class.call(font_with("post" => post, "head" => head,
                                                "hhea" => mismatched))
        expect(issues.first.severity).to eq("warning")
        matching = Struct.new(:caret_slope_run, :caret_slope_rise).new(213, 1000)
        issues = described_class.call(font_with("post" => post, "head" => head,
                                                "hhea" => matching))
        expect(issues).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeXavgcharwidthCheck do
      def hmtx_with(widths)
        Struct.new(:h_metrics) do
          def parsed?
            true
          end
        end.new(widths.map { |w| { advance_width: w, lsb: 0 } })
      end

      it ".code returns :'opentype/xavgcharwidth'" do
        expect(described_class.code).to eq(:"opentype/xavgcharwidth")
      end

      it "compares xAvgCharWidth with the hmtx average for OS/2 v3" do
        os2 = Struct.new(:version, :x_avg_char_width).new(3, 1000)
        hhea = Struct.new(:number_of_h_metrics).new(2)
        maxp = Struct.new(:num_glyphs).new(2)
        font = font_with("OS/2" => os2, "hmtx" => hmtx_with([1000, 1000]),
                         "hhea" => hhea, "maxp" => maxp)
        expect(described_class.call(font)).to eq([])
        close = Struct.new(:version, :x_avg_char_width).new(3, 995)
        f2 = font_with("OS/2" => close, "hmtx" => hmtx_with([1000, 1000]),
                       "hhea" => hhea, "maxp" => maxp)
        issues = described_class.call(f2)
        expect(issues.first.severity).to eq("info")
        far = Struct.new(:version, :x_avg_char_width).new(3, 900)
        f3 = font_with("OS/2" => far, "hmtx" => hmtx_with([1000, 1000]),
                       "hhea" => hhea, "maxp" => maxp)
        issues = described_class.call(f3)
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message).to include("which corresponds to the average")
      end
    end
  end

  # Wave 13: opentype fvar/varfont/font-version/name-length checks.
  describe "fontspector parity wave 13" do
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

    def fake_name(mapping)
      recs = mapping.map do |id, value|
        Struct.new(:platform_id, :encoding_id, :language_id, :name_id, :string)
          .new(3, 1, 1033, id, value)
      end
      name = Struct.new(:name_records) do
        def decode_all_strings; end

        def english_name(name_id)
          rec = name_records.find { |r| r.name_id == name_id }
          rec&.string
        end
      end
      name.new(recs)
    end

    def axis(tag, min, default, max, name_id = 256)
      Struct.new(:axis_tag, :min_value, :default_value, :max_value, :axis_name_id)
        .new(tag, min, default, max, name_id)
    end

    def fvar_table(axes, instances = [])
      Struct.new(:axes, :instances).new(axes, instances)
    end

    describe Fontisan::Audit::Checks::OpentypeFvarAxisRangesCorrectCheck do
      it ".code returns :'opentype/fvar/axis_ranges_correct'" do
        expect(described_class.code).to eq(:"opentype/fvar/axis_ranges_correct")
      end

      it "flags instance coordinates and bad axis ranges" do
        instances = [{ name_id: 2, coordinates: [100.0, 0.0] }]
        fvar = fvar_table([axis("wdth", 100.0, 100.0, 100.0),
                           axis("wght", 400.0, 400.0, 400.0)], instances)
        font = font_with("fvar" => fvar, "name" => fake_name({ 2 => "Regular" }))
        issues = described_class.call(font)
        expect(issues.first.message).to include("wght coordinate of 0, expected between 1 and 1000")
        ital = [{ name_id: 2, coordinates: [100.0, 400.0, 2.0] }]
        bad = fvar_table([axis("wdth", 100.0, 100.0, 100.0),
                          axis("wght", 400.0, 400.0, 400.0),
                          axis("ital", 0.0, 0.0, 2.0)], ital)
        issues = described_class.call(font_with("fvar" => bad,
                                                "name" => fake_name({ 2 => "Regular" })))
        expect(issues.map(&:message).join).to include("range of values for the \"ital\" axis")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeFvarRegularCoordsCorrectCheck do
      it ".code returns :'opentype/fvar/regular_coords_correct'" do
        expect(described_class.code).to eq(:"opentype/fvar/regular_coords_correct")
      end

      it "flags wrong Regular coordinates and missing Regular" do
        instances = [{ name_id: 2, coordinates: [500.0, 20.0] }]
        fvar = fvar_table([axis("wght", 400.0, 400.0, 400.0),
                           axis("opsz", 0.0, 0.0, 0.0)], instances)
        font = font_with("fvar" => fvar, "name" => fake_name({ 2 => "Regular" }))
        issues = described_class.call(font)
        expect(issues.map(&:message).join).to include("wght coordinate of 500, expected 400")
        expect(issues.map(&:message).join).to include("opsz coordinate of 20")
        none = fvar_table([axis("wght", 400.0, 400.0, 400.0)],
                          [{ name_id: 3, coordinates: [500.0] }])
        issues = described_class.call(font_with("fvar" => none,
                                                "name" => fake_name({ 3 => "Medium" })))
        expect(issues.first.message).to include("\"Regular\" instance not present.")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeFontVersionCheck do
      it ".code returns :'opentype/font_version'" do
        expect(described_class.code).to eq(:"opentype/font_version")
      end

      it "matches head fontRevision against name ID 5" do
        head = Struct.new(:font_revision).new(1.0)
        name = fake_name({ 5 => "Version 1.000" })
        expect(described_class.call(font_with("head" => head, "name" => name))).to eq([])
        name = fake_name({ 5 => "Version 2.000" })
        issues = described_class.call(font_with("head" => head, "name" => name))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("head table: 1, name table: 2")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeVarfontFoundryDefinedTagNameCheck do
      it ".code returns :'opentype/varfont/foundry_defined_tag_name'" do
        expect(described_class.code)
          .to eq(:"opentype/varfont/foundry_defined_tag_name")
      end

      it "flags lowercase and invalid unregistered axis tags" do
        lower = fvar_table([axis("abcd", 0.0, 0.0, 1.0)])
        issues = described_class.call(font_with("fvar" => lower))
        expect(issues.map(&:message).join).to include("must begin with an uppercase letter")
        mixed = fvar_table([axis("Abcd", 0.0, 0.0, 1.0)])
        issues = described_class.call(font_with("fvar" => mixed))
        expect(issues.map(&:message).join).to include("only uppercase letters or digits")
        expect(described_class.call(font_with("fvar" => fvar_table([axis("ABCD", 0.0, 0.0, 1.0)])))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeVarfontDistinctInstanceRecordsCheck do
      it ".code returns :'opentype/varfont/distinct_instance_records'" do
        expect(described_class.code)
          .to eq(:"opentype/varfont/distinct_instance_records")
      end

      it "warns on duplicated instance records" do
        instances = [{ name_id: 2, coordinates: [400.0], postscript_name_id: 6 },
                     { name_id: 2, coordinates: [400.0], postscript_name_id: 6 }]
        fvar = fvar_table([axis("wght", 100.0, 400.0, 900.0)], instances)
        font = font_with("fvar" => fvar, "name" => fake_name({ 2 => "Regular" }))
        issues = described_class.call(font)
        expect(issues.first.message).to eq("Instance Regular with coordinates [400.0] is duplicated")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeVarfontValidNameidsCheck do
      it ".code returns :'opentype/varfont/valid_nameids'" do
        expect(described_class.code).to eq(:"opentype/varfont/valid_nameids")
      end

      it "flags out-of-range and missing name IDs" do
        fvar = fvar_table([axis("wght", 100.0, 400.0, 900.0, 10)])
        font = font_with("fvar" => fvar, "name" => fake_name({ 2 => "Regular" }))
        issues = described_class.call(font)
        expect(issues.map(&:message).join).to include("Axis name ID 10 is missing in the name table")
        expect(issues.map(&:message).join).to include("Axis name ID 10 () is out of range")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeVarfontValidDefaultInstanceNameidsCheck do
      it ".code returns :'opentype/varfont/valid_default_instance_nameids'" do
        expect(described_class.code)
          .to eq(:"opentype/varfont/valid_default_instance_nameids")
      end

      it "flags a default instance with a non-default subfamily name" do
        instances = [{ name_id: 300, coordinates: [400.0] }]
        fvar = fvar_table([axis("wght", 100.0, 400.0, 900.0)], instances)
        name = fake_name({ 2 => "Regular", 6 => "Foo-Regular", 300 => "ExtraLight" })
        issues = described_class.call(font_with("fvar" => fvar, "name" => name))
        expect(issues.first.message).to include("ExtraLight instance has the same coordinates")
        no_default = fvar_table([axis("wght", 100.0, 400.0, 900.0)],
                                [{ name_id: 2, coordinates: [500.0] }])
        issues = described_class.call(font_with("fvar" => no_default,
                                                "name" => fake_name({ 2 => "Regular" })))
        expect(issues.first.message).to eq("The font does not have a default instance.")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeVarfontStatAxisRecordForEachAxisCheck do
      it ".code returns :'opentype/varfont/STAT_axis_record_for_each_axis'" do
        expect(described_class.code)
          .to eq(:"opentype/varfont/STAT_axis_record_for_each_axis")
      end

      it "fails when STAT misses an fvar axis" do
        stat = [1, 0, 8, 1].pack("nnnn") + [18].pack("N") + [0, 0].pack("nN") +
          ["wght"].pack("a4") + [256, 0].pack("nn")
        fvar = fvar_table([axis("wght", 100.0, 400.0, 900.0)])
        expect(described_class.call(font_with("fvar" => fvar,
                                              "STAT" => stat))).to eq([])
        fvar2 = fvar_table([axis("wdth", 100.0, 100.0, 100.0)])
        issues = described_class.call(font_with("fvar" => fvar2, "STAT" => stat))
        expect(issues.first.message).to include("* wdth")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeFamilyNamingRecommendationsCheck do
      it ".code returns :'opentype/family_naming_recommendations'" do
        expect(described_class.code)
          .to eq(:"opentype/family_naming_recommendations")
      end

      it "flags too-long name records" do
        name = fake_name({ 6 => "A" * 64 })
        issues = described_class.call(font_with("name" => name))
        expect(issues.first.severity).to eq("info")
        expect(issues.first.message).to include("POSTSCRIPT_NAME")
        expect(issues.first.message).to include("(64 > 63)")
        expect(described_class.call(font_with("name" => fake_name({ 6 => "Short" })))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeGlyfUnusedDataCheck do
      it ".code returns :'opentype/glyf_unused_data'" do
        expect(described_class.code).to eq(:"opentype/glyf_unused_data")
      end

      it "compares the glyf length with the last loca offset" do
        loca = [0, 4, 8].pack("n3")
        head = Struct.new(:index_to_loc_format).new(0)
        good = font_with("glyf" => "x" * 16, "loca" => loca, "head" => head)
        expect(described_class.call(good)).to eq([])
        unused = font_with("glyf" => "x" * 20, "loca" => loca, "head" => head)
        expect(described_class.call(unused).first.message).to include("Unused data")
        missing = font_with("glyf" => "x" * 4, "loca" => loca, "head" => head)
        expect(described_class.call(missing).first.message).to include("Missing data")
      end
    end

    describe Fontisan::Audit::Checks::OpentypeVendorIdCheck do
      it ".code returns :'opentype/vendor_id' and skips without config" do
        expect(described_class.code).to eq(:"opentype/vendor_id")
        expect(described_class.call(font_with({}))).to eq([])
      end
    end
  end

  # Wave 14: universal GDEF/colour checks and the config-gated skips.
  describe "fontspector parity wave 14" do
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

    def gdef_with(class_gid:, class_value:, lig_caret: nil)
      header = [1, 0, 12, 0, lig_caret ? 20 : 0, 0].pack("n6")
      classdef = [1, class_gid, 1, class_value].pack("n4")
      header + classdef + (lig_caret || "")
    end

    def cmap_for(mapping)
      Struct.new(:unicode_mappings).new(mapping)
    end

    def hmtx_with(widths)
      Struct.new(:metrics) do
        def parsed?
          true
        end

        def metric_for(gid)
          metrics.key?(gid) ? { advance_width: metrics[gid], lsb: 0 } : nil
        end
      end.new(widths)
    end

    describe Fontisan::Audit::Checks::OpentypeGdefSpacingMarksCheck do
      it ".code returns :'opentype/GDEF_spacing_marks'" do
        expect(described_class.code).to eq(:"opentype/GDEF_spacing_marks")
      end

      it "warns about mark-class glyphs with positive advance width" do
        tables = {
          "GDEF" => gdef_with(class_gid: 5, class_value: 3),
          "hmtx" => hmtx_with(5 => 500),
          "hhea" => Struct.new(:number_of_h_metrics).new(1),
          "maxp" => Struct.new(:num_glyphs).new(10),
        }
        issues = described_class.call(font_with(tables))
        expect(issues.first.message).to include("* glyph5")
        tables["hmtx"] = hmtx_with(5 => 0)
        expect(described_class.call(font_with(tables))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::UniversalArabicSpacingSymbolsCheck do
      it ".code returns :arabic_spacing_symbols" do
        expect(described_class.code).to eq(:arabic_spacing_symbols)
      end

      it "flags spacing symbols in the GDEF mark class" do
        font = font_with("cmap" => cmap_for(0xFBB2 => 7),
                         "GDEF" => gdef_with(class_gid: 7, class_value: 3))
        issues = described_class.call(font)
        expect(issues.first.message).to eq("U+FBB2 is defined in GDEF as a mark (class 3).")
        clean = font_with("cmap" => cmap_for(0xFBB2 => 7),
                          "GDEF" => gdef_with(class_gid: 7, class_value: 1))
        expect(described_class.call(clean)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::UniversalLegacyAccentsCheck do
      it ".code returns :legacy_accents" do
        expect(described_class.code).to eq(:legacy_accents)
      end

      it "flags zero-width and mark-class legacy accents" do
        tables = {
          "cmap" => cmap_for(0x0060 => 3),
          "GDEF" => gdef_with(class_gid: 3, class_value: 3),
          "hmtx" => hmtx_with(3 => 0),
          "hhea" => Struct.new(:number_of_h_metrics).new(1),
          "maxp" => Struct.new(:num_glyphs).new(10),
        }
        issues = described_class.call(font_with(tables))
        expect(issues.map(&:message).join).to include("Width of legacy accent \"glyph3\" is zero")
        expect(issues.map(&:message).join).to include("defined in GDEF as a mark")
        tables["hmtx"] = hmtx_with(3 => 400)
        tables["GDEF"] = gdef_with(class_gid: 3, class_value: 1)
        expect(described_class.call(font_with(tables))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::UniversalLigatureCaretsCheck do
      it ".code returns :ligature_carets" do
        expect(described_class.code).to eq(:ligature_carets)
      end

      it "warns when ligature carets are missing or incomplete" do
        no_carets = gdef_with(class_gid: 5, class_value: 4)
        issues = described_class.call(font_with("GDEF" => no_carets))
        expect(issues.first.message).to include("lacks caret position values")
        empty_carets = [4, 0].pack("nn") + [1, 0].pack("nn")
        gdef = gdef_with(class_gid: 5, class_value: 4, lig_caret: empty_carets)
        issues = described_class.call(font_with("GDEF" => gdef))
        expect(issues.first.message).to include("lacks caret position values")
        with_carets = [6, 1, 4].pack("nnn") + [1, 1, 5].pack("nnn")
        gdef = gdef_with(class_gid: 5, class_value: 4, lig_caret: with_carets)
        expect(described_class.call(font_with("GDEF" => gdef))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::UniversalColorCpalBrightnessCheck do
      it ".code returns :color_cpal_brightness" do
        expect(described_class.code).to eq(:color_cpal_brightness)
      end

      it "warns about COLRv0 layers with very dark or bright colours" do
        cpal = Struct.new(:color_records).new([{ red: 0, green: 0, blue: 0, alpha: 255 }])
        layer = Struct.new(:glyph_id, :palette_index).new(9, 0)
        colr = Struct.new(:version, :layer_records).new(0, [layer])
        issues = described_class.call(font_with("CPAL" => cpal, "COLR" => colr))
        expect(issues.first.message).to include("* glyph9")
        bright = Struct.new(:color_records).new([{ red: 128, green: 128, blue: 128, alpha: 255 }])
        expect(described_class.call(font_with("CPAL" => bright, "COLR" => colr))).to eq([])
      end
    end

    describe "config-gated universal checks" do
      [
        Fontisan::Audit::Checks::UniversalRequiredNameIdsCheck,
        Fontisan::Audit::Checks::UniversalHasGlyphsCheck,
        Fontisan::Audit::Checks::UniversalHasUnicodesCheck,
        Fontisan::Audit::Checks::UniversalHasFeaturesCheck,
        Fontisan::Audit::Checks::UniversalFileSizeCheck,
        Fontisan::Audit::Checks::UniversalFieldValuesCheck,
        Fontisan::Audit::Checks::UniversalFontdataNamecheckCheck,
      ].each do |klass|
        it "#{klass.name.split('::').last} reports no issues without configuration" do
          expect(klass.call(font_with({}))).to eq([])
        end
      end
    end
  end

  # Wave 15: Google Fonts profile checks (name-table, OS/2, colour tables).
  describe "fontspector parity wave 15" do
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

        def english_name(name_id)
          rec = name_records.find { |r| r.name_id == name_id }
          rec&.string
        end
      end
      name.new(recs)
    end

    describe Fontisan::Audit::Checks::GooglefontsNameFamilynameFirstCharCheck do
      it "flags family names starting with a digit" do
        bad = font_with("name" => fake_name([[1, "1badname"]]))
        expect(described_class.call(bad).first.message)
          .to eq("Font family name '1badname' begins with a digit!")
        ok = font_with("name" => fake_name([[1, "Mada"]]))
        expect(described_class.call(ok)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsNameDescriptionMaxLengthCheck do
      it "warns on descriptions over 200 characters" do
        long = fake_name([[10, "a" * 201]])
        expect(described_class.call(font_with("name" => long)).first.severity).to eq("warning")
        ok = fake_name([[10, "a" * 200]])
        expect(described_class.call(font_with("name" => ok))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsNameVersionFormatCheck do
      it "requires Version X.Y format strings" do
        ok = font_with("name" => fake_name([[5, "Version 1.000; extra"]]))
        expect(described_class.call(ok)).to eq([])
        bad = font_with("name" => fake_name([[5, "invalid-version"]]))
        issues = described_class.call(bad)
        expect(issues.first.message).to include("Current version string is: \"invalid-version\"")
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsNameLineBreaksCheck do
      it "flags line breaks in name entries" do
        bad = font_with("name" => fake_name([[1, "bad\nstring"]]))
        expect(described_class.call(bad).first.message).to eq("Name entry 1 on platform 3 contains a line-break.")
        ok = font_with("name" => fake_name([[1, "fine"]]))
        expect(described_class.call(ok)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsNameRfnCheck do
      it "fails on Reserved Font Name matching the family and warns otherwise" do
        bad = fake_name([[1, "Nunito"],
                         [0, "Copyright 2022 with Reserved Font Name Nunito."]])
        expect(described_class.call(font_with("name" => bad)).first.severity).to eq("error")
        warn = fake_name([[1, "Nunito"],
                          [0, "Copyright 2022 with Reserved Font Name OldName."]])
        expect(described_class.call(font_with("name" => warn)).first.severity).to eq("warning")
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsNameIllegalParticlesCheck do
      it "flags VF and version-number particles" do
        vf = fake_name([[1, "Foo VF"]])
        expect(described_class.call(font_with("name" => vf)).first.message)
          .to include("Should be 'Foo'.")
        ver = fake_name([[16, "Foo v1.2 Bar"]])
        issues = described_class.call(font_with("name" => ver))
        expect(issues.first.message).to include("nameID TYPOGRAPHIC_FAMILY_NAME")
        expect(described_class.call(font_with("name" => fake_name([[1, "Foo Bar"]])))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsSeparatorGlyphsCheck do
      it "warns about missing separator glyph codepoints" do
        cmap = Struct.new(:unicode_mappings).new({ 0x2028 => 5 })
        issues = described_class.call(font_with("cmap" => cmap))
        expect(issues.first.message).to eq("Missing separator glyph U+2029")
        both = Struct.new(:unicode_mappings).new({ 0x2028 => 5, 0x2029 => 6 })
        expect(described_class.call(font_with("cmap" => both))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsVarfontHasHvarCheck do
      it "requires HVAR for variable fonts" do
        bad = font_with("fvar" => Object.new)
        expect(described_class.call(bad).first.message).to include("HVAR table")
        ok = font_with("fvar" => Object.new, "HVAR" => true)
        expect(described_class.call(ok)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsVarfontSlntNeedsItalicCheck do
      def fvar_with_tags(*tags)
        axes = tags.map { |t| Struct.new(:axis_tag).new(t) }
        Struct.new(:axes).new(axes)
      end

      it "warns when slnt has no ital axis" do
        issues = described_class.call(font_with("fvar" => fvar_with_tags("slnt")))
        expect(issues.first.message).to include("has a 'slnt' (Slant) axis but no 'ital' axis")
        ok = font_with("fvar" => fvar_with_tags("slnt", "ital"))
        expect(described_class.call(ok)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsFstypeCheck do
      it "flags non-zero fsType values with restriction texts" do
        os2 = Struct.new(:fs_type).new(0x0002)
        issues = described_class.call(font_with("OS/2" => os2))
        expect(issues.first.message).to include("must not be modified")
        expect(issues.first.message).to include("No such DRM restrictions")
        ok = Struct.new(:fs_type).new(0)
        expect(described_class.call(font_with("OS/2" => ok))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsUnitsperemCheck do
      it "flags huge and tiny em sizes" do
        large = Struct.new(:units_per_em).new(5000)
        expect(described_class.call(font_with("head" => large)).first.message)
          .to include("may be too large")
        tiny = Struct.new(:units_per_em).new(8)
        expect(described_class.call(font_with("head" => tiny)).first.message)
          .to include("typically these: [16, 32, 64")
        ok = Struct.new(:units_per_em).new(1000)
        expect(described_class.call(font_with("head" => ok))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsUseTypoMetricsCheck do
      it "requires fsSelection bit 7 and skips CJK fonts" do
        os2 = Struct.new(:fs_selection).new(0)
        issues = described_class.call(font_with("OS/2" => os2))
        expect(issues.first.message).to include("USE_TYPO_METRICS")
        ok = Struct.new(:fs_selection).new(0x0080)
        expect(described_class.call(font_with("OS/2" => ok))).to eq([])
        cjk_cmap = Struct.new(:unicode_mappings).new(
          (0x4E00...(0x4E00 + 151)).to_h { |cp| [cp, cp] },
        )
        expect(described_class.call(font_with("OS/2" => os2, "cmap" => cjk_cmap))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsNoObliqueBitCheck do
      it "flags the OBLIQUE fsSelection bit" do
        os2 = Struct.new(:fs_selection).new(0x0200)
        issues = described_class.call(font_with("OS/2" => os2))
        expect(issues.first.message).to include("OBLIQUE bit (bit 9) is set")
        ok = Struct.new(:fs_selection).new(0)
        expect(described_class.call(font_with("OS/2" => ok))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsColorFontsCheck do
      it "flags the COLR/SVG mismatches" do
        v0_svg = font_with("COLR" => [0].pack("n"), "SVG " => true)
        expect(described_class.call(v0_svg).first.message).to include("COLR v0 table")
        v1 = font_with("COLR" => [1].pack("n"))
        expect(described_class.call(v1).first.message).to include("COLRv1 but no SVG")
        var_svg = font_with("SVG " => true, "fvar" => true)
        msgs = described_class.call(var_svg).map(&:message)
        expect(msgs.join).to include("variable font and SVG does not support")
        expect(msgs.join).to include("Font only has an SVG table")
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsHasTtfautohintParamsCheck do
      it "reports the params, or fails when they are missing" do
        hinted = fake_name([[5, "Version 1.000; ttfautohint (v1.8.4) -l 8 -r 50"]])
        issues = described_class.call(font_with("name" => hinted))
        expect(issues.first.severity).to eq("info")
        expect(issues.first.message).to eq("Font has ttfautohint params (-l 8 -r 50)")
        plain = fake_name([[5, "Version 1.000"]])
        expect(described_class.call(font_with("name" => plain))).to eq([])
        empty = fake_name([[5, "Version 1.000; ttfautohint (v1.8.4) "]])
        issues = described_class.call(font_with("name" => empty))
        expect(issues.first.severity).to eq("error")
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsParametricAxesHiddenCheck do
      def fvar_axis(tag, flags)
        Struct.new(:axis_tag, :flags).new(tag, flags)
      end

      it "requires the HIDDEN_AXIS flag on parametric axes" do
        bad = Struct.new(:axes).new([fvar_axis("XOPQ", 0)])
        issues = described_class.call(font_with("fvar" => bad))
        expect(issues.first.message).to include("Parametric axis 'XOPQ' (Thick Stroke)")
        ok = Struct.new(:axes).new([fvar_axis("XOPQ", 1)])
        expect(described_class.call(font_with("fvar" => ok))).to eq([])
      end
    end
  end

  describe "fontspector parity wave 16" do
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

    def gdef_class_bytes(gid, klass)
      header = [1, 0, 12, 0, 0, 0].pack("n6")
      class_def = [1, gid, 1, klass].pack("n4")
      header + class_def
    end

    describe Fontisan::Audit::Checks::StatInStaticsCheck do
      def stat_bytes(axis_tags, indices)
        count = indices.size
        axes_offset = 18
        values_offset = axes_offset + (axis_tags.size * 8)
        hdr = [1, 1, 8, axis_tags.size, axes_offset, count, values_offset]
          .pack("nnnnNnN")
        axes = axis_tags.map { |tag| [tag].pack("a4") + [256, 0].pack("nn") }.join
        records = indices.map do |index|
          [1, index, 0, 0].pack("nnnn") + [0].pack("N")
        end
        rel = []
        pos = count * 2
        records.each do |rec|
          rel << pos
          pos += rec.bytesize
        end
        hdr + axes + rel.pack("n*") + records.join
      end

      it ".code returns :STAT_in_statics" do
        expect(described_class.code).to eq(:STAT_in_statics)
      end

      it "fails when a static font has two STAT values for the same axis" do
        data = stat_bytes(["wght"], [0, 0])
        issues = described_class.call(font_with("STAT" => data))
        expect(issues.size).to eq(1)
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("'wght' axis (2)")
      end

      it "passes with a single entry per axis and skips variable fonts" do
        ok = font_with("STAT" => stat_bytes(["wght"], [0]))
        expect(described_class.call(ok)).to eq([])
        variable = font_with("STAT" => stat_bytes(["wght"], [0, 0]), "fvar" => true)
        expect(described_class.call(variable)).to eq([])
        expect(described_class.call(font_with({}))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::WhitespaceInkCheck do
      it ".code returns :whitespace_ink" do
        expect(described_class.code).to eq(:whitespace_ink)
      end

      it "flags whitespace codepoints mapped to a glyph with ink" do
        base = Fontisan::FontLoader.load("spec/fixtures/fonts/MonaSansVF/MonaSansVF[wght,opsz].ttf")
        a_gid = base.table("cmap").unicode_mappings[0x41]
        cmap = Struct.new(:unicode_mappings).new({ 0x20 => a_gid })
        wrapper = Struct.new(:base, :cmap) do
          def has_table?(tag) = tag == "cmap" || base.has_table?(tag)
          def table(tag) = tag == "cmap" ? cmap : base.table(tag)
          def table_data(tag) = base.table_data(tag)
        end.new(base, cmap)
        issues = described_class.call(wrapper)
        expect(issues.first.message).to include("* A")
        expect(issues.first.severity).to eq("error")
      end

      it "passes when the space glyph has no ink" do
        base = Fontisan::FontLoader.load("spec/fixtures/fonts/MonaSansVF/MonaSansVF[wght,opsz].ttf")
        expect(described_class.call(base)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::NestedComponentsCheck do
      it ".code returns :nested_components" do
        expect(described_class.code).to eq(:nested_components)
      end

      it "flags glyphs whose components are themselves composites" do
        font = Fontisan::FontLoader.load("spec/fixtures/fonts/MonaSansVF/MonaSansVF[wght,opsz].ttf")
        issues = described_class.call(font)
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("* Dcroat")
        expect(described_class.call(font_with({}))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::TransformedComponentsCheck do
      it ".code returns :transformed_components" do
        expect(described_class.code).to eq(:transformed_components)
      end

      it "passes when there are no transformed components" do
        font = Fontisan::FontLoader.load("spec/fixtures/fonttools/TestTTF.ttf")
        expect(described_class.call(font)).to eq([])
        expect(described_class.call(font_with({}))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeGdefMarkCharsCheck do
      it ".code returns :opentype/GDEF_mark_chars" do
        expect(described_class.code).to eq(:"opentype/GDEF_mark_chars")
      end

      it "warns about mark characters outside the GDEF mark class" do
        cmap = Struct.new(:unicode_mappings).new({ 0x301 => 5 })
        font = font_with("GDEF" => nil, "cmap" => cmap)
        issues = described_class.call(font)
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message).to include("U+0301 (glyph5)")
      end

      it "passes non-mark characters and skips without GDEF" do
        cmap = Struct.new(:unicode_mappings).new({ 0x41 => 1 })
        font = font_with("GDEF" => nil, "cmap" => cmap)
        expect(described_class.call(font)).to eq([])
        expect(described_class.call(font_with("cmap" => cmap))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeGdefNonMarkCharsCheck do
      it ".code returns :opentype/GDEF_non_mark_chars" do
        expect(described_class.code).to eq(:"opentype/GDEF_non_mark_chars")
      end

      it "warns when a non-mark character is in the GDEF mark class" do
        cmap = Struct.new(:unicode_mappings).new({ 0x41 => 1 })
        font = font_with("GDEF" => gdef_class_bytes(1, 3), "cmap" => cmap)
        issues = described_class.call(font)
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message).to include("U+0041 (glyph1)")
      end

      it "accepts marks in the mark class" do
        cmap = Struct.new(:unicode_mappings).new({ 0x301 => 1 })
        font = font_with("GDEF" => gdef_class_bytes(1, 3), "cmap" => cmap)
        expect(described_class.call(font)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeGlyfNonTransformedDuplicateComponentsCheck do
      it ".code returns the check code" do
        expect(described_class.code)
          .to eq(:"opentype/glyf_non_transformed_duplicate_components")
      end

      it "passes when there are no duplicate components" do
        font = Fontisan::FontLoader.load("spec/fixtures/fonttools/TestTTF.ttf")
        expect(described_class.call(font)).to eq([])
        expect(described_class.call(font_with({}))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypePointsOutOfBoundsCheck do
      it ".code returns :opentype/points_out_of_bounds" do
        expect(described_class.code).to eq(:"opentype/points_out_of_bounds")
      end

      it "passes when all glyph points lie inside their bounds" do
        font = Fontisan::FontLoader.load("spec/fixtures/fonttools/TestTTF.ttf")
        expect(described_class.call(font)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeHmtxCffNumGlyphsCheck do
      it ".code returns :opentype/hmtx_cff_num_glyphs" do
        expect(described_class.code).to eq(:"opentype/hmtx_cff_num_glyphs")
      end

      it "passes a self-consistent CFF font and skips TrueType" do
        otf = Fontisan::FontLoader.load("spec/fixtures/fonttools/TestOTF.otf")
        expect(described_class.call(otf)).to eq([])
        ttf = Fontisan::FontLoader.load("spec/fixtures/fonttools/TestTTF.ttf")
        expect(described_class.call(ttf)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeNamePostscriptVsCffCheck do
      it ".code returns :opentype/name/postscript_vs_cff" do
        expect(described_class.code).to eq(:"opentype/name/postscript_vs_cff")
      end

      it "fails when the name table PS name differs from the CFF FontName" do
        cff = Struct.new(:font_names).new(["TestFont"])
        name = fake_name([[6, "OtherName"]])
        issues = described_class.call(font_with("CFF " => cff, "name" => name))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message)
          .to include("Name table PostScript name 'OtherName' does not match")
      end

      it "fails when the CFF has more than one font name" do
        cff = Struct.new(:font_names).new(["A", "B"])
        issues = described_class.call(font_with("CFF " => cff))
        expect(issues.first.message).to include("Unexpected number of font names")
      end

      it "passes a CFF font with a matching name and skips TrueType" do
        cff = Struct.new(:font_names).new(["TestFont"])
        name = fake_name([[6, "TestFont"]])
        expect(described_class.call(font_with("CFF " => cff, "name" => name))).to eq([])
        expect(described_class.call(font_with("name" => name))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsGaspCheck do
      it ".code returns :googlefonts/gasp" do
        expect(described_class.code).to eq(:"googlefonts/gasp")
      end

      it "reports the gasp ranges and warns about unnecessary ranges" do
        font = Fontisan::FontLoader.load("spec/fixtures/fonttools/TestTTF.ttf")
        issues = described_class.call(font)
        expect(issues.first.severity).to eq("info")
        expect(issues.first.message).to include("These are the ppm ranges")
        expect(issues.map(&:message).join).to include("range of 8 that may be unnecessary")
      end

      it "fails when the gasp table is missing and skips CFF fonts" do
        issues = described_class.call(font_with({}))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("Font is missing the 'gasp' table")
        expect(described_class.call(font_with("CFF " => true))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsOldTtfautohintCheck do
      it ".code returns :googlefonts/old_ttfautohint" do
        expect(described_class.code).to eq(:"googlefonts/old_ttfautohint")
      end

      it "warns on old ttfautohint versions" do
        name = fake_name([[5, "Version 1.000; ttfautohint (v1.8.3) -l 8"]])
        issues = described_class.call(font_with("name" => name))
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message)
          .to include("ttfautohint used in font = 1.8.3; latest = 1.8.4")
      end

      it "fails to parse non-semver versions and reports undetected versions" do
        bad = fake_name([[5, "Version 1.000; ttfautohint (v1.8.4.7-5d5b) -l 8"]])
        issues = described_class.call(font_with("name" => bad))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("Failed to parse ttfautohint version values")
        undetected = fake_name([[5, "Version 1.000"]])
        info = described_class.call(font_with("name" => undetected)).first
        expect(info.severity).to eq("info")
        expect(info.message).to include("Version 1.000")
      end

      it "accepts the latest version" do
        name = fake_name([[5, "Version 1.000; ttfautohint (v1.8.4) -l 8"]])
        expect(described_class.call(font_with("name" => name))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsNameLicenseUrlCheck do
      let(:ofl_desc) do
        "This Font Software is licensed under the SIL Open Font License, " \
          "Version 1.1. This license is available with a FAQ at: " \
          "https://openfontlicense.org"
      end

      it ".code returns :googlefonts/name/license_url" do
        expect(described_class.code).to eq(:"googlefonts/name/license_url")
      end

      it "accepts a matching OFL license URL" do
        name = fake_name([[13, ofl_desc], [14, "https://openfontlicense.org"]])
        expect(described_class.call(font_with("name" => name))).to eq([])
      end

      it "flags an inconsistent license URL" do
        name = fake_name([[13, ofl_desc], [14, "https://example.com/"]])
        issues = described_class.call(font_with("name" => name))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("Licensing inconsistency")
      end

      it "warns about http URLs and old OFL URLs" do
        desc = ofl_desc.sub("https://openfontlicense.org", "http://openfontlicense.org")
        name = fake_name([[13, desc], [14, "http://scripts.sil.org/OFL"]])
        messages = described_class.call(font_with("name" => name)).map(&:message)
        expect(messages.join).to include("Please consider using HTTPS URLs in the license description")
        expect(messages.join).to include("Please consider using HTTPS URLs in the license info URL")
        expect(messages.join).to include("OFL url is no longer")
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsVendorIdCheck do
      it ".code returns :googlefonts/vendor_id" do
        expect(described_class.code).to eq(:"googlefonts/vendor_id")
      end

      it "warns on editor default and unknown vendor IDs" do
        os2 = Struct.new(:ach_vend_id).new("UKWN")
        issues = described_class.call(font_with("OS/2" => os2))
        expect(issues.first.message).to include("'UKWN', a font editor default")
        unknown = Struct.new(:ach_vend_id).new("NONE")
        issues = described_class.call(font_with("OS/2" => unknown))
        expect(issues.first.message).to include("is not yet recognized")
      end

      it "accepts a registered vendor ID" do
        os2 = Struct.new(:ach_vend_id).new("GOOG")
        expect(described_class.call(font_with("OS/2" => os2))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsFamilyNameComplianceCheck do
      it ".code returns :googlefonts/family_name_compliance" do
        expect(described_class.code).to eq(:"googlefonts/family_name_compliance")
      end

      it "fails camelcased names unless they are exceptions" do
        issues = described_class.call(font_with("name" => fake_name([[1, "GollyGhost"]])))
        expect(issues.first.message).to include("is a CamelCased name")
        expect(described_class.call(font_with("name" => fake_name([[1, "KoHo"]])))).to eq([])
      end

      it "fails abbreviations unless they are listed and allows SC endings" do
        issues = described_class.call(font_with("name" => fake_name([[1, "DTL Prokyon"]])))
        expect(issues.first.message).to include("contains an abbreviation")
        expect(described_class.call(font_with("name" => fake_name([[1, "PT Sans"]])))).to eq([])
        expect(described_class.call(font_with("name" => fake_name([[1, "Amatic SC"]])))).to eq([])
      end

      it "fails forbidden characters and lowercase starts" do
        issues = described_class.call(font_with("name" => fake_name([[1, "KonKhmer_SleokChher"]])))
        expect(issues.map(&:message).join).to include("characters which are not allowed")
        issues = described_class.call(font_with("name" => fake_name([[1, "cabin"]])))
        expect(issues.first.message).to include("doesn't start with an uppercase letter")
        expect(described_class.call(font_with("name" => fake_name([[1, "Nunito"]])))).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsNameMandatoryEntriesCheck do
      it ".code returns :googlefonts/name/mandatory_entries" do
        expect(described_class.code).to eq(:"googlefonts/name/mandatory_entries")
      end

      it "requires family, subfamily, full name, PS name, designer and version" do
        complete = fake_name([[1, "A"], [2, "B"], [4, "C"], [6, "D"], [9, "E"], [5, "F"]])
        expect(described_class.call(font_with("name" => complete))).to eq([])
        missing = fake_name([[1, "A"], [2, "B"], [4, "C"], [6, "D"], [5, "F"]])
        issues = described_class.call(font_with("name" => missing))
        expect(issues.first.severity).to eq("error")
        expect(issues.first.message).to include("nameId=9 (DESIGNER)")
      end
    end
  end

  describe "fontspector parity wave 17" do
    let(:ttf) { Fontisan::FontLoader.load("spec/fixtures/fonttools/TestTTF.ttf") }
    let(:otf) { Fontisan::FontLoader.load("spec/fixtures/fonttools/TestOTF.otf") }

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

    def fake_post(names, version: 2.0, raw: 0x00020000)
      Struct.new(:version, :version_raw, :num_glyphs_v2, :glyph_names)
        .new(version, raw, names.length, names)
    end

    def stat_bytes(axes:, values:)
      axes_bytes = axes.map { |tag, name_id, ordering| [tag].pack("a4") + [name_id, ordering].pack("nn") }.join
      values_at = 20 + axes_bytes.bytesize
      header = [1, 0, 8, axes.length, 20, values.length, values_at].pack("nnnnNnN")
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
      [1, axis_index, flags, name_id, (value * 65_536)].pack("nnnnN")
    end

    describe Fontisan::Audit::Checks::ValidGlyphnamesCheck do
      it ".code returns :valid_glyphnames" do
        expect(described_class.code).to eq(:valid_glyphnames)
      end

      it "passes the test fonts" do
        expect(described_class.call(ttf)).to eq([])
        expect(described_class.call(otf)).to eq([])
      end

      it "flags invalid, long and duplicate names" do
        names = [".notdef", "bad name", "a" * 40, "dup", "dup"]
        font = font_with(
          "post" => fake_post(names),
          "maxp" => Struct.new(:num_glyphs).new(names.length),
        )
        issues = described_class.call(font)
        messages = issues.map(&:message)
        expect(messages.join).to include("do not comply with naming conventions")
        expect(messages.join).to include("bad name")
        expect(messages.join).to include("too long")
        expect(messages.join).to include("occur more than once")
      end
    end

    describe Fontisan::Audit::Checks::EmptyLettersCheck do
      it ".code returns :empty_letters" do
        expect(described_class.code).to eq(:empty_letters)
      end

      it "passes the test fonts" do
        expect(described_class.call(ttf)).to eq([])
        expect(described_class.call(otf)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::BaseHasWidthCheck do
      it ".code returns :base_has_width" do
        expect(described_class.code).to eq(:base_has_width)
      end

      it "passes the test fonts" do
        expect(described_class.call(ttf)).to eq([])
        expect(described_class.call(otf)).to eq([])
      end

      it "flags a zero-width base glyph and a non-zero zero-width character" do
        hmtx = Struct.new(:h_metrics) do
          def parsed? = true

          def metric_for(gid)
            { advance_width: gid.zero? ? 0 : 500 }
          end
        end.new([{ advance_width: 0 }])
        cmap = Struct.new(:unicode_mappings).new({ 0x41 => 0, 0x200B => 1 })
        font = font_with(
          "hmtx" => hmtx,
          "hhea" => Struct.new(:number_of_h_metrics).new(1),
          "maxp" => Struct.new(:num_glyphs).new(2),
          "cmap" => cmap,
        )
        issues = described_class.call(font)
        expect(issues.first.message).to include("glyph0 (Some(65))")
        expect(issues.last.message).to include("U+200B ZERO WIDTH SPACE has non-zero advance width: 500")
      end
    end

    describe Fontisan::Audit::Checks::AltCaronCheck do
      it ".code returns :alt_caron" do
        expect(described_class.code).to eq(:alt_caron)
      end

      it "passes the test fonts" do
        expect(described_class.call(ttf)).to eq([])
        expect(described_class.call(otf)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::ContourCountCheck do
      it ".code returns :contour_count" do
        expect(described_class.code).to eq(:contour_count)
      end

      it "passes the test fonts" do
        expect(described_class.call(ttf)).to eq([])
        expect(described_class.call(otf)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::OpentypeMonospaceCheck do
      it ".code returns :opentype/monospace" do
        expect(described_class.code).to eq(:"opentype/monospace")
      end

      it "passes the test fonts" do
        expect(described_class.call(ttf)).to eq([])
        expect(described_class.call(otf)).to eq([])
      end

      it "fails when a required table is missing" do
        issues = described_class.call(font_with({}))
        expect(issues.first.message).to eq("Font is missing a required table: hhea")
      end
    end

    describe Fontisan::Audit::Checks::StatStringsCheck do
      it ".code returns :STAT_strings" do
        expect(described_class.code).to eq(:STAT_strings)
      end

      it "flags AxisValues for non-ital axes whose name contains Italic" do
        stat = stat_bytes(
          axes: [["wght", 256, 0]],
          values: [stat_format1(axis_index: 0, name_id: 257, value: 400)],
        )
        record = Struct.new(:platform_id, :encoding_id, :language_id, :name_id, :string)
          .new(3, 1, 1033, 257, "Regular Italic")
        name = Struct.new(:name_records) do
          def decode_all_strings; end
        end.new([record])
        font = font_with("STAT" => stat, "name" => name)
        issues = described_class.call(font)
        expect(issues.first.message).to include("should not contain \"Italic\": 257")
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsStatAxisOrderCheck do
      it ".code returns :googlefonts/STAT/axis_order" do
        expect(described_class.code).to eq(:"googlefonts/STAT/axis_order")
      end

      it "reports a missing STAT table and the ordering summary" do
        issues = described_class.call(ttf)
        expect(issues.first.message).to eq("All of the fonts lack a STAT table.")
        stat = stat_bytes(axes: [["wght", 256, 1], ["ital", 258, 0]], values: [])
        issues = described_class.call(font_with("STAT" => stat))
        expect(issues.first.message).to include("\tital-wght: 1")
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsStatOpszNotElidedCheck do
      it ".code returns :googlefonts/STAT/opsz_not_elided" do
        expect(described_class.code).to eq(:"googlefonts/STAT/opsz_not_elided")
      end

      it "warns when an opsz AxisValue is elidable" do
        stat = stat_bytes(
          axes: [["opsz", 256, 0]],
          values: [stat_format1(axis_index: 0, name_id: 257, value: 20, flags: 2)],
        )
        issues = described_class.call(font_with("STAT" => stat))
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message).to include("'20' is marked as elidable")
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsVerticalMetricsCheck do
      it ".code returns :googlefonts/vertical_metrics" do
        expect(described_class.code).to eq(:"googlefonts/vertical_metrics")
      end

      it "flags OS/2.sTypoLineGap on the test fonts" do
        [ttf, otf].each do |font|
          issues = described_class.call(font)
          expect(issues.map(&:message).join).to include("OS/2.sTypoLineGap is 200; it should be 0")
        end
      end

      it "fails when the font lacks a family name" do
        expect { described_class.call(font_with({})) }
          .to raise_error(RuntimeError, "Font lacks a family name")
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsNameLicenseCheck do
      it ".code returns :googlefonts/name/license" do
        expect(described_class.code).to eq(:"googlefonts/name/license")
      end

      it "skips without sibling license files" do
        expect(described_class.call(ttf)).to eq([])
      end
    end

    describe Fontisan::Audit::Checks::GooglefontsMetaScriptLangTagsCheck do
      it ".code returns :googlefonts/meta/script_lang_tags" do
        expect(described_class.code).to eq(:"googlefonts/meta/script_lang_tags")
      end

      it "warns when the meta table is missing" do
        issues = described_class.call(ttf)
        expect(issues.first.severity).to eq("warning")
        expect(issues.first.message).to include("does not have a 'meta' table")
      end

      it "dumps dlng and slng tags and reports missing ones" do
        dlng = "Latn,Cyrl,"
        slng = "Latn,"
        dlng_offset = 40
        slng_offset = dlng_offset + dlng.bytesize
        header = [1, 0, 0, 2].pack("NNNN")
        records = ["dlng", [dlng_offset, dlng.bytesize].pack("NN"),
                   "slng", [slng_offset, slng.bytesize].pack("NN")].join
        meta = header + records + dlng + slng
        issues = described_class.call(font_with("meta" => meta))
        expect(issues.map(&:message)).to eq(["\"Latn, Cyrl\"", "\"Latn\""])

        only_dlng = [header.sub("\x00\x00\x00\x02", "\x00\x00\x00\x01"),
                     "dlng", [28, dlng.bytesize].pack("NN"), dlng].join
        issues = described_class.call(font_with("meta" => only_dlng))
        expect(issues.last.message).to include("Please specify which languages and scripts this font supports.")
      end
    end
  end

  describe Fontisan::Audit::CheckRegistry do
    it ".for(:fontspector) returns the wave-1..23 parity checks" do
      checks = described_class.for(:fontspector)
      expect(checks.size).to eq(229)
      expect(checks).to include(Fontisan::Audit::Checks::SfntVersionCheck)
      expect(checks).to include(Fontisan::Audit::Checks::WhitespaceWidthsCheck)
      expect(checks).to include(Fontisan::Audit::Checks::DsigCheck)
      expect(checks).to include(Fontisan::Audit::Checks::ControlCharsCheck)
      expect(checks).to include(Fontisan::Audit::Checks::SmartDropoutCheck)
      expect(checks).to include(Fontisan::Audit::Checks::Gpos7Check)
      expect(checks).to include(Fontisan::Audit::Checks::VttVoltDataCheck)
      expect(checks).to include(Fontisan::Audit::Checks::GposKerningInfoCheck)
      expect(checks).to include(Fontisan::Audit::Checks::UniqueGlyphnamesCheck)
      expect(checks).to include(Fontisan::Audit::Checks::OpentypeUnitsperemCheck)
      expect(checks).to include(Fontisan::Audit::Checks::OpentypeMaxpVersionCheck)
      expect(checks).to include(Fontisan::Audit::Checks::ValidGlyphnamesCheck)
      expect(checks).to include(Fontisan::Audit::Checks::OpentypeMonospaceCheck)
      expect(checks).to include(Fontisan::Audit::Checks::GooglefontsVerticalMetricsCheck)
    end
  end
end
