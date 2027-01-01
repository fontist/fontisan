# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe Fontisan::Face do
  # A real `name` table (format 0) built from [platform, encoding, language,
  # name_id, text] records, so the specs exercise the real parser and the
  # read-fonts name ranking with no doubles.
  def name_table(records)
    storage = "".b
    recs = "".b
    records.each do |platform, encoding, language, id, text|
      raw = platform == 1 ? text.b : text.encode("UTF-16BE").b
      recs << [platform, encoding, language, id, raw.bytesize,
               storage.bytesize].pack("nnnnnn")
      storage << raw
    end
    [0, records.length, 6 + (records.length * 12)].pack("nnn") + recs + storage
  end

  # A real `meta` table (version 1) with string_tag data maps.
  def meta_table(entries)
    count = entries.length
    offset = 16 + (count * 12)
    recs = "".b
    data = "".b
    entries.each do |tag, text|
      raw = text.b
      recs << tag.ljust(4, " ").b
      recs << [offset + data.bytesize, raw.bytesize].pack("NN")
      data << raw
    end
    [1, 0, 0, count].pack("NNNN") + recs + data
  end

  # A format 4 subtable with [start, end, idDelta] segments (plus the caller's
  # 0xFFFF sentinel).
  def format4(segments)
    count = segments.length
    [4, 16 + (8 * count), 0, count * 2, 4, 1, 0].pack("nnnnnnn") +
      segments.map { |_, finish, _| finish }.pack("n*") +
      [0].pack("n") +
      segments.map { |start, _, _| start }.pack("n*") +
      segments.map { |_, _, delta| delta }.pack("n*") +
      [0, 0].pack("n*")
  end

  # A format 12 subtable over [start, end, startGlyph] groups.
  def format12(groups)
    [12, 0, 16 + (12 * groups.length), 0, groups.length].pack("nnNNN") +
      groups.map { |start, finish, gid| [start, finish, gid].pack("NNN") }.join
  end

  # A cmap table from [platform, encoding, subtable bytes] records.
  def cmap_table(records)
    offset = 4 + (records.length * 8)
    directory = "".b
    data = "".b
    records.each do |platform, encoding, subtable|
      directory << [platform, encoding, offset + data.bytesize].pack("nnN")
      data << subtable
    end
    [0, records.length].pack("nn") + directory + data
  end

  def with_sfnt(tables)
    Dir.mktmpdir("face-spec") do |dir|
      path = File.join(dir, "test.ttf")
      # SfntBuilder precomputes offsets in the given order and then writes
      # the records sorted by tag, so hand it the tables already sorted.
      File.binwrite(path, Fontisan::SfntBuilder.build(flavor: 0x00010000,
                                                      tables: tables.sort.to_h))
      yield path
    end
  end

  def load_fixture(name, index: 0)
    Fontisan::FontLoader.load(font_fixture_path("MonaSansVF", name),
                              font_index: index, mode: :full, lazy: true)
  end

  let(:mona_path) { fixture_path("fonts/MonaSansVF/MonaSansVF[wght,opsz].ttf") }
  let(:c059_path) { fixture_path("fonts/type1/urw/C059-Bold.ttf") }
  let(:rupali_path) { fixture_path("fonts/Rupali/Rupali_0.72.ttf") }
  let(:source_sans_path) { font_fixture_path("SourceSans3", "SourceSans3-Regular.otf") }
  let(:cjk_path) { font_fixture_path("NotoSerifCJK", "NotoSerifCJK.ttc") }

  describe "name helpers" do
    it "normalises style names and compares them" do
      expect(described_class.norm("Semi Bold")).to eq("semibold")
      expect(described_class.norm("Bold Italic")).to eq("bolditalic")
      expect(described_class.base_style("Bold {wght:650}")).to eq("Bold")
      expect(described_class.base_style("Regular")).to eq("Regular")
      expect(described_class.same_style?("Regular ", "regular")).to be(true)
      expect(described_class.same_style?("Regular", "Italic")).to be(false)
    end

    it "infers weight and italic from style names" do
      {
        "ExtraLight" => 200, "UltraLight" => 200, "SemiBold" => 600,
        "DemiBold" => 600, "ExtraBold" => 800, "UltraBold" => 800,
        "Hairline" => 100, "Thin" => 100, "Light" => 300, "Medium" => 500,
        "Bold" => 700, "Black" => 900, "Heavy" => 900, "Regular" => 400
      }.each do |style, weight|
        expect(described_class.style_weight(style)).to eq(weight)
      end
      ["Italic", "Bold Italic", "Oblique", "SemiOblique", "It"].each do |style|
        expect(described_class.style_italic?(style)).to be(true)
      end
      expect(described_class.style_italic?("Regular")).to be(false)
    end

    it "keeps typographic names, legacy names, aliases and the legacy split" do
      with_sfnt("name" => name_table([
                                       [3, 1, 0x409, 1, "Legacy Sans"],
                                       [3, 1, 0x409, 2, "Regular"],
                                       [3, 1, 0x409, 4, "Legacy Sans Bold"],
                                       [3, 1, 0x409, 6, "LegacySans-Bold"],
                                       [3, 1, 0x409, 16, "Legacy Sans Display"],
                                       [3, 1, 0x409, 17, "Bold"],
                                     ])) do |path|
        font = Fontisan::FontLoader.load(path, mode: :full, lazy: true)
        names = described_class.names(font)
        expect(names.family).to eq("Legacy Sans Display")
        expect(names.style).to eq("Bold")
        expect(names.legacy_family).to eq("Legacy Sans")
        expect(names.legacy_style).to eq("Regular")
        expect(names.legacy_family_split?).to be(true)
        expect(names.full_name).to eq("Legacy Sans Bold")
        expect(names.postscript_name).to eq("LegacySans-Bold")
        # The legacy subfamily is no alias of a split family.
        expect(names.style_aliases).to eq(["Bold"])
        expect(names.family_aliases).to eq(["Legacy Sans", "Legacy Sans Display"])
        expect(names.wws).to be_nil
      end
    end

    it "reports WWS names only when they differ and sorts unique aliases" do
      with_sfnt("name" => name_table([
                                       [3, 1, 0x409, 1, "Kepler Std"],
                                       [3, 1, 0x409, 2, "Light Display"],
                                       [3, 1, 0x409, 16, "Kepler Std"],
                                       [3, 1, 0x409, 17, "Light Display"],
                                       [3, 1, 0x409, 21, "Kepler Std Display"],
                                       [3, 1, 0x409, 22, "Light"],
                                       [3, 1, 0x804, 16, "别名字体"],
                                       [3, 1, 0x409, 16, "   "],
                                     ])) do |path|
        font = Fontisan::FontLoader.load(path, mode: :full, lazy: true)
        names = described_class.names(font)
        expect(names.wws).to eq(["Kepler Std Display", "Light"])
        expect(names.family_aliases).to eq(["Kepler Std", "别名字体"])
        expect(names.style_aliases).to eq(["Light Display"])
      end
    end

    it "needs comparable languages for a legacy split" do
      with_sfnt("name" => name_table([
                                       [3, 1, 0x409, 1, "Legacy Sans"],
                                       [3, 1, 0x804, 1, "Localized Sans"],
                                       [3, 1, 0x804, 2, "Localized Medium"],
                                       [3, 1, 0x804, 16, "Localized Sans"],
                                       [3, 1, 0x409, 17, "Medium"],
                                     ])) do |path|
        font = Fontisan::FontLoader.load(path, mode: :full, lazy: true)
        names = described_class.names(font)
        expect(names.legacy_family_split?).to be(false)
        expect(names.family_aliases).to eq(["Legacy Sans", "Localized Sans"])
        expect(names.style_aliases).to eq(["Localized Medium", "Medium"])
      end
    end

    it "prefers US English name records" do
      with_sfnt("name" => name_table([
                                       [3, 1, 0x411, 1, "テスト"],
                                       [3, 1, 0x409, 1, "Fixture"],
                                       [1, 0, 0, 2, "Mac Regular"],
                                     ])) do |path|
        font = Fontisan::FontLoader.load(path, mode: :full, lazy: true)
        names = described_class.names(font)
        expect(names.family).to eq("Fixture")
        expect(names.style).to eq("Mac Regular")
      end
    end

    it "reads the real fixture names" do
      font = Fontisan::FontLoader.load(rupali_path, mode: :full, lazy: true)
      names = described_class.names(font)
      expect(names.family).to eq("রূপালী")
      expect(names.postscript_name).to eq("Rupali")
    end
  end

  describe "kind, PANOSE and style traits" do
    it "classifies from PANOSE, then IBM class, then the family name" do
      latin = ->(serif, proportion) { [2, serif, 5, proportion, 5, 0, 0, 0, 0, 0] }
      expect(described_class::Kind.classify(latin.call(2, 3), 0, false, "Garamond")).to eq("serif")
      expect(described_class::Kind.classify(latin.call(6, 3), 0, false, "Rockwell")).to eq("slab_serif")
      expect(described_class::Kind.classify(latin.call(11, 3), 0, false, "Inter")).to eq("sans_serif")
      expect(described_class::Kind.classify(latin.call(11, 9), 0, false, "Inter")).to eq("monospaced")
      expect(described_class::Kind.classify([3, 0, 0, 0, 0, 0, 0, 0, 0, 0], 0, false, "Brush")).to eq("script")
      expect(described_class::Kind.classify(Array.new(10, 0), 8, false, "Untitled")).to eq("sans_serif")
      expect(described_class::Kind.classify(Array.new(10, 0), 0, true, "Untitled")).to eq("monospaced")
      expect(described_class::Kind.classify(Array.new(10, 0), 0, false, "JetBrains Mono")).to eq("monospaced")
      expect(described_class::Kind.classify(Array.new(10, 0), 0, false, "Roboto Slab")).to eq("slab_serif")
      expect(described_class::Kind.classify(Array.new(10, 0), 0, false, "Plain")).to eq("other")
      expect(described_class::Kind.classify(Array.new(10, 0), 12, false, "Dingbats")).to eq("symbol")
    end

    it "measures PANOSE distance over the digits both faces set" do
      a = [2, 2, 5, 3, 5, 4, 5, 2, 2, 4]
      b = [2, 11, 5, 3, 5, 4, 5, 2, 2, 4]
      expect(described_class.panose_distance(a, a)).to eq(0)
      expect(described_class.panose_distance(a, b)).to eq(9)
      expect(described_class.panose_distance(a, Array.new(10, 0))).to be_nil
    end

    it "reads the kind of real fixture faces" do
      mona = Fontisan::FontLoader.load(mona_path, mode: :full, lazy: true)
      kind = described_class.kind(mona)
      expect(kind.format).to eq("variable")
      expect(kind.class).to eq("sans_serif")

      c059 = Fontisan::FontLoader.load(c059_path, mode: :full, lazy: true)
      expect(described_class.kind(c059).class).to eq("slab_serif")
      expect(described_class.kind(c059).format).to eq("truetype")

      source_sans = Fontisan::FontLoader.load(source_sans_path, mode: :full, lazy: true)
      expect(described_class.kind(source_sans).format).to eq("opentype")

      rupali = Fontisan::FontLoader.load(rupali_path, mode: :full, lazy: true)
      expect(described_class.kind(rupali).class).to eq("other")
    end

    it "reads weight and italic traits" do
      c059 = Fontisan::FontLoader.load(c059_path, mode: :full, lazy: true)
      expect(described_class.traits(c059)).to have_attributes(weight: 700, italic: false)

      mona = Fontisan::FontLoader.load(mona_path, mode: :full, lazy: true)
      expect(described_class.traits(mona)).to have_attributes(weight: 400, italic: false)
    end
  end

  describe "menu group" do
    it "classifies the CJK group and native family" do
      cjk = Fontisan::FontLoader.load(cjk_path, font_index: 0, mode: :full, lazy: true)
      info = described_class.group(cjk)
      expect(info.group).to eq("japanese")
      expect(info.native).to be_nil

      source_sans = Fontisan::FontLoader.load(source_sans_path, mode: :full, lazy: true)
      expect(described_class.group(source_sans).group).to eq("western")
    end

    it "maps languages and tags to groups" do
      expect(described_class::Group.group_of_language(3, 0x0411)).to eq("japanese")
      expect(described_class::Group.group_of_language(3, 0x0804)).to eq("chinese_simplified")
      expect(described_class::Group.group_of_language(3, 0x0404)).to eq("chinese_traditional")
      expect(described_class::Group.group_of_language(3, 0x0412)).to eq("korean")
      expect(described_class::Group.group_of_tag("zh-Hant")).to eq("chinese_traditional")
      expect(described_class::Group.group_of_tag("ja-Jpan")).to eq("japanese")
      expect(described_class::Group.group_of_tag("en-Latn")).to be_nil
    end

    it "reads the group declaration from the meta table" do
      tables = {
        "name" => name_table([[3, 1, 0x409, 1, "CJK Test"],
                              [3, 1, 0x409, 2, "Regular"]]),
        "meta" => meta_table("dlng" => "Jpan", "slng" => "Hans"),
      }
      with_sfnt(tables) do |path|
        font = Fontisan::FontLoader.load(path, mode: :full, lazy: true)
        expect(described_class.group(font).group).to eq("japanese")
        meta = font.table("meta")
        expect(meta.script_lang_tags("dlng")).to eq(["Jpan"])
        expect(meta.script_lang_tags("slng")).to eq(["Hans"])
      end
    end

    it "decides a pan-CJK family by its region tag when it lists several code pages" do
      os2 = [1].pack("n") + ("\x00" * 76) +
        [1 << 17 | 1 << 18 | 1 << 19 | 1 << 20 | 1 << 21, 0].pack("NN")
      with_sfnt("name" => name_table([[3, 1, 0x409, 1, "CJK Sans TC"],
                                      [3, 1, 0x409, 2, "Regular"]]),
                "OS/2" => os2) do |path|
        font = Fontisan::FontLoader.load(path, mode: :full, lazy: true)
        expect(described_class.group(font).group).to eq("chinese_traditional")
      end
    end
  end

  describe "line metrics and vertical metrics" do
    it "reads line metrics from the fixture tables" do
      source_sans = Fontisan::FontLoader.load(source_sans_path, mode: :full, lazy: true)
      line = described_class.line_metrics(source_sans)
      expect(line).to have_attributes(
        units_per_em: 1000.0, ascent: 1000.0, descent: -326.0, leading: 0.0,
        typo_ascent: 1000.0, cap_height: 660.0, x_height: 486.0
      )

      mona = Fontisan::FontLoader.load(mona_path, mode: :full, lazy: true)
      line = described_class.line_metrics(mona)
      expect(line).to have_attributes(
        units_per_em: 1000.0, ascent: 1090.0, descent: -320.0,
        typo_ascent: 1090.0, cap_height: 729.0, x_height: 517.0
      )
    end

    it "reads the em box and ICF box from BASE and the cap-height fallback" do
      source_sans = Fontisan::FontLoader.load(source_sans_path, mode: :full, lazy: true)
      expect(described_class.em_box_with_source(source_sans)).to eq([[830.0, -170.0], "ideographic"])
      expect(described_class.icf_box(source_sans)).to eq([780.0, -120.0])

      cjk = Fontisan::FontLoader.load(cjk_path, font_index: 0, mode: :full, lazy: true)
      expect(described_class.em_box_with_source(cjk)).to eq([[880.0, -120.0], "ideographic"])
      expect(described_class.declared_em_box(cjk)).to eq([880.0, -120.0])
      expect(described_class.ideographic_em_box(cjk)).to eq([880.0, -120.0])
      expect(described_class.icf_box(cjk)).to eq([834.0, -74.0])

      mona = Fontisan::FontLoader.load(mona_path, mode: :full, lazy: true)
      expect(described_class.em_box_with_source(mona)).to eq([[864.5, -135.5], "cap_height"])
      expect(described_class.declared_em_box(mona)).to eq([864.5, -135.5])
      expect(described_class.ideographic_em_box(mona)).to be_nil
      expect(described_class.icf_box(mona)).to eq([814.5, -85.5])
    end

    it "reads vertical advances and origins from vmtx, VORG and the em box" do
      cjk = Fontisan::FontLoader.load(cjk_path, font_index: 0, mode: :full, lazy: true)
      expect(described_class.v_advance(cjk, 0)).to eq(1000.0)
      expect(described_class.v_origin(cjk, 0)).to eq(880.0)
      expect(described_class.v_advance(cjk, 1)).to eq(1000.0)
      expect(described_class.v_origin(cjk, 1)).to eq(880.0)

      vhea = cjk.table("vhea")
      vmtx = cjk.table("vmtx")
      vmtx.parse_with_context(vhea.number_of_long_ver_metrics,
                              cjk.table("maxp").num_glyphs)
      expect(vhea.number_of_long_ver_metrics).to eq(65_064)
      expect(vmtx.metric_for(0)).to eq(advance_height: 1000, top_side_bearing: 0)
      expect(vmtx.metric_for(1)).to eq(advance_height: 1000, top_side_bearing: 880)

      vorg = cjk.table("VORG")
      expect(vorg.default_vert_origin_y).to eq(880)
      expect(vorg.vertical_origin_y(0)).to eq(880)

      base = cjk.table("BASE")
      expect(base.baseline_tags).to eq(["icfb", "icft", "ideo", "romn"])
      expect(base.coordinates_for("ideo", "idtp")).to eq([-120, nil])
      expect(base.coordinates_for("icfb", "icft")).to eq([-74, 834])
    end
  end

  describe "features and coverage" do
    it "lists feature tags and stylistic set names" do
      source_sans = Fontisan::FontLoader.load(source_sans_path, mode: :full, lazy: true)
      features = described_class.features(source_sans)
      expect(features.tags).to include("liga", "ss01", "kern")
      expect(features.stylistic_sets[1]).to eq("Serifed I (▲ i)")
      expect(features.stylistic_sets[10]).to eq("Dotted zero [ 0 ]")

      rupali = Fontisan::FontLoader.load(rupali_path, mode: :full, lazy: true)
      expect(described_class.features(rupali).tags).to eq([])
    end

    it "reports character coverage and glyph mapping" do
      mona = Fontisan::FontLoader.load(mona_path, mode: :full, lazy: true)
      expect(described_class.codepoint_count(mona)).to eq(546)
      ranges = described_class.coverage_ranges(mona)
      expect(ranges.first).to eq([32, 126])
      expect(ranges.length).to eq(68)
      expect(ranges.sum { |start, finish| finish - start + 1 }).to eq(546)
      expect(described_class.glyph_for(mona, "A")).to eq(2)
      expect(described_class.char_for_glyph(mona, 2)).to eq("A")
      expect(described_class.covers?(mona, "A")).to be(true)
      expect(described_class.covers?(mona, "中")).to be(false)
      expect(described_class.chars(mona).first).to eq([" ", 1])
    end

    it "uses the best Unicode cmap (format 12 over format 4) for coverage and glyph lookup" do
      bmp = format4([[0x41, 0x43, (2 - 0x41) & 0xffff], [0xFFFF, 0xFFFF, 1]])
      full = format12([[0x41, 0x41, 10], [0x20021, 0x20021, 41_317]])
      with_sfnt("cmap" => cmap_table([[3, 1, bmp], [0, 4, full]])) do |path|
        font = Fontisan::FontLoader.load(path, mode: :full, lazy: true)
        expect(described_class.codepoint_count(font)).to eq(2)
        expect(described_class.coverage_ranges(font)).to eq([[0x41, 0x41], [0x20021, 0x20021]])
        expect(described_class.glyph_for(font, "\u{20021}")).to eq(41_317)
        expect(described_class.covers?(font, "\u{20021}")).to be(true)
        expect(described_class.covers?(font, "B")).to be(false)
      end
    end

    it "resolves the layout table info from GSUB and GPOS" do
      source_sans = Fontisan::FontLoader.load(source_sans_path, mode: :full, lazy: true)
      gsub = described_class.shape_table_info(source_sans, table: "GSUB")
      expect(gsub.script).to eq("DFLT")
      expect(gsub.language).to be_nil
      expect(gsub.features).to eq(["ccmp", "liga"])
      expect(gsub.lookups).to eq([12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 70])

      without_liga = described_class.shape_table_info(source_sans, table: "GSUB",
                                                                   features: ["-liga"])
      expect(without_liga.features).to eq(["ccmp"])

      latn = described_class.shape_table_info(source_sans, table: "GSUB",
                                                           script: "latn",
                                                           language: "TRK ")
      expect(latn.script).to eq("latn")
      expect(latn.language).to eq("TRK ")

      gpos = described_class.shape_table_info(source_sans, table: "GPOS")
      expect(gpos.features).to include("kern")
    end
  end

  describe "instance PostScript names (TN 5902)" do
    it "names named instances, arbitrary points and the default point" do
      mona = Fontisan::FontLoader.load(mona_path, mode: :full, lazy: true)
      expect(described_class.instance_postscript_name(mona, {})).to eq("MonaSansVF-Regular")
      expect(described_class.instance_postscript_name(mona, { "wght" => 700 }))
        .to eq("MonaSansVF_700wght")
      expect(described_class.instance_postscript_name(mona, { "wght" => 550 }))
        .to eq("MonaSansVF_550wght")
      # A named instance takes its own postScriptNameID.
      expect(described_class.instance_postscript_name(mona, { "wght" => 300, "opsz" => 72 }))
        .to eq("MonaSansVF-DisplayLight")
    end

    it "returns nil for a static face" do
      source_sans = Fontisan::FontLoader.load(source_sans_path, mode: :full, lazy: true)
      expect(described_class.instance_postscript_name(source_sans, {})).to be_nil
    end

    it "builds TN 5902 names with fixed-point decimals and digests" do
      expect(described_class::Psname.fixed_decimal(0)).to eq("0")
      expect(described_class::Psname.fixed_decimal(32_768)).to eq("0.5")
      expect(described_class::Psname.fixed_decimal(-190_054)).to eq("-2.9")
      expect(described_class::Psname.fixed_decimal(1)).to eq("0.00002")
      expect(described_class::Psname.fixed_decimal(6_553_600)).to eq("100")
      expect(described_class::Psname.legal("Fix (ture)/Bold+2_x")).to eq("FixtureBold+2_x")
      expect(described_class::Psname.keep("Fixed Bold 2")).to eq("FixedBold2")
      expect(described_class::Psname.truncate("A" * 80).length).to eq(63)
    end

    it "shortens long names without colliding" do
      head = "A" * 61
      a = described_class::Psname.join("Family", "#{head}B")
      b = described_class::Psname.join("Family", "#{head}C")
      expect(a).not_to eq(b)
      expect(a.length).to be <= 63
      expect(b.length).to be <= 63
      expect(described_class::Psname.join("NotoSansKR", "Thin")).to eq("NotoSansKR-Thin")
    end
  end
end
