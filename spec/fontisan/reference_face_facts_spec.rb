# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe "Reference.facts and Reference.instance_postscript_name" do
  let(:mona_path) { fixture_path("fonts/MonaSansVF/MonaSansVF[wght,opsz].ttf") }
  let(:source_sans_path) { font_fixture_path("SourceSans3", "SourceSans3-Regular.otf") }
  let(:ttc_path) { font_fixture_path("DinaRemasterII", "DinaRemasterII.ttc") }
  let(:type1_path) { fixture_path("fonts/type1/quicksand.pfb") }
  let(:rupali_path) { fixture_path("fonts/Rupali/Rupali_0.72.ttf") }

  def assert_no_floats(value)
    case value
    when Hash then value.each_value { |v| assert_no_floats(v) }
    when Array then value.each { |v| assert_no_floats(v) }
    when Float then raise "unexpected Float: #{value}"
    end
  end

  # A one-record (0,4) format 12 cmap over [start, end, startGlyph] groups.
  def format12_cmap(groups)
    subtable = [12, 0, 16 + (12 * groups.length), 0, groups.length].pack("nnNNN") +
      groups.map { |start, finish, gid| [start, finish, gid].pack("NNN") }.join
    [0, 1].pack("nn") + [0, 4, 12].pack("nnN") + subtable
  end

  # rubocop:disable-next RSpec/MultipleExpectations -- one face, every section.
  it "returns one typed FaceFacts per face with the canonical sections" do
    faces = Fontisan::Reference.facts(mona_path)
    expect(faces).to all(be_a(Fontisan::Reference::FaceFacts))
    face = faces.first
    expect(face.index).to eq(0)
    expect(face.format).to eq("ttf")
    expect(face.names.family).to eq("Mona Sans VF")
    expect(face.names.style).to eq("Regular")
    expect(face.names.postscript_name).to eq("MonaSansVF-Regular")
    expect(face.traits.weight).to eq(400)
    expect(face.traits.italic?).to be(false)
    expect(face.kind.format).to eq("variable")
    expect(face.kind.class).to eq("sans_serif")
    expect(face.kind.panose).to eq(Array.new(10, 0))
    expect(face.group.group).to eq("western")
    expect(face.group.native).to be_nil
    expect(face.line_metrics).to have_attributes(
      units_per_em: 1000, ascent: 1090, descent: -320, leading: 0,
      typo_ascent: 1090, cap_height: 729, x_height: 517
    )
    expect(face.vertical.em_box).to eq([865, -136])
    expect(face.vertical.em_box_source).to eq("cap_height")
    expect(face.vertical.declared_em_box).to eq([865, -136])
    expect(face.vertical.ideographic_em_box).to be_nil
    expect(face.vertical.icf_box).to eq([815, -86])
    expect(face.features.tags).to include("liga", "kern")
    expect(face.features.stylistic_sets).to include("1" => "Square dots")
    expect(face.variable?).to be(true)
    expect(face.axes.map(&:tag)).to eq(["wght", "opsz", "ital"])
    expect(face.axes.first).to have_attributes(
      tag: "wght", min_raw: 13_107_200, default_raw: 13_107_200,
      max_raw: 58_982_400, name_id: 256
    )
    expect(face.named_instance_count).to eq(16)
    expect(face.coverage.codepoints).to eq(546)
    expect(face.coverage.ranges.first).to eq([32, 126])
    expect(face.coverage.ranges.length).to eq(68)
    expect(face.coverage.ranges.sum { |start, finish| finish - start + 1 }).to eq(546)
    expect(face.coverage.ranges_truncated?).to be(false)
  end

  it "caps coverage ranges at 8,192 and flags truncation" do
    groups = (0...8193).map do |i|
      cp = 0x1000 + (i * 2)
      [cp, cp, 1]
    end
    Dir.mktmpdir("facts-ranges") do |dir|
      path = File.join(dir, "ranges.ttf")
      File.binwrite(path, Fontisan::SfntBuilder.build(
                            flavor: 0x00010000, tables: { "cmap" => format12_cmap(groups) },
                          ))
      face = Fontisan::Reference.facts(path).first
      expect(face.coverage.codepoints).to eq(8193)
      expect(face.coverage.ranges.length).to eq(8192)
      expect(face.coverage.ranges_truncated?).to be(true)
    end
  end

  it "keeps WWS names as a family/style pair when they differ" do
    faces = Fontisan::Reference.facts(fixture_path("fonts/Rupali/Rupali_0.72.ttf"))
    expect(faces.first.names.wws).to be_nil
  end

  it "emits canonical JSON with string keys and no floats" do
    faces = Fontisan::Reference.facts(source_sans_path)
    data = faces.first.data
    expect(data.keys).to eq(data.keys.sort)
    assert_no_floats(data)
    json = Fontisan::Reference.canonical_json(data)
    expect(json).to eq(Fontisan::Reference.canonical_json(data))
    expect(JSON.parse(json)["vertical"]["em_box"]).to eq([830, -170])
  end

  it "returns one entry per collection member" do
    faces = Fontisan::Reference.facts(ttc_path)
    expect(faces.map(&:index)).to eq([0, 1])
    expect(faces.map { |face| face.names.family }.uniq).to eq(["DinaRemasterII"])
  end

  it "keeps the Reference error surfaces" do
    expect { Fontisan::Reference.facts("/nonexistent/font.ttf") }
      .to raise_error(Errno::ENOENT)
    expect { Fontisan::Reference.facts(type1_path) }
      .to raise_error(Fontisan::InvalidFontError, /Malformed font data/)
  end

  it "supports the TN 5902 instance PostScript name operation" do
    expect(Fontisan::Reference.instance_postscript_name(mona_path)).to eq("MonaSansVF-Regular")
    expect(Fontisan::Reference.instance_postscript_name(mona_path, coords: { "wght" => 550 }))
      .to eq("MonaSansVF_550wght")
    expect(Fontisan::Reference.instance_postscript_name(mona_path, coords: { "wght" => 700 }))
      .to eq("MonaSansVF_700wght")
    expect(Fontisan::Reference.instance_postscript_name(source_sans_path)).to be_nil
  end

  it "runs inside a non-main Ractor on the Ruby tier" do
    ractor = Ractor.new(rupali_path) do |path|
      faces = Fontisan::Reference.facts(path)
      [faces.first.names.family, faces.first.line_metrics.ascent,
       faces.first.vertical.em_box]
    end
    expect(ractor.value).to eq(["রূপালী", 1794, [1374, -674]])
  end

  it "records the tier that served the new operations" do
    Fontisan::Engine.reset!
    facts_tier = Fontisan::Engine.resolve(:facts, source_sans_path)
    Fontisan::Reference.facts(source_sans_path)
    expect(Fontisan::Engine.served_by(:facts)).to eq(facts_tier)

    options = { coords: { "wght" => 550 } }
    ps_tier = Fontisan::Engine.resolve(:instance_postscript_name, mona_path, options)
    Fontisan::Reference.instance_postscript_name(mona_path, **options)
    expect(Fontisan::Engine.served_by(:instance_postscript_name)).to eq(ps_tier)
  end
end
