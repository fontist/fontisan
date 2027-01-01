# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require_relative "support/corpus_paths"
require_relative "../../scripts/corpus/generate_facts_goldens"

# corpus/goldens/facts: one facts golden per non-malformed manifest row
# (fontist/fontisan#576). The large tier is generated in the nightly job
# (TIER=large).
RSpec.describe FactsGoldens do # rubocop:disable RSpec/SpecFilePathFormat
  let(:tier) { ENV.fetch("TIER", "ci") }
  let(:ids) { described_class.entries(tier).map { |e| e["id"] } }
  let(:files) do
    Dir.glob(File.join(described_class.golden_dir(tier), "*.json")).map { |p| File.basename(p, ".json") }.sort
  end

  it "has exactly one golden per non-malformed manifest row of the tier" do
    expect(files).to eq(ids.sort)
    expect(ids).to include("fonttools-test-ttc", "source-sans-3-vf-upright-ttf")
  end

  it "assigns every non-malformed manifest row to exactly one golden tier" do
    all = JSON.parse(File.read(described_class::MANIFEST)).fetch("fonts")
      .reject { |f| f["id"].match?(described_class::MALFORMED) }
      .map { |f| f["id"] }
    expect(described_class::GOLDEN_DIRS.keys.flat_map { |t| described_class.entries(t).map { |e| e["id"] } })
      .to match_array(all)
  end

  it "gives every golden its file basename and no absolute path anywhere" do
    files.each do |id|
      text = File.read(described_class.golden_path(tier, id))
      doc = JSON.parse(text)
      expect(doc["file"]).to eq(File.basename(doc["file"]))
      expect(text).not_to include(described_class::ROOT)
    end
  end

  it "has one face per collection member" do
    expected = { "fonttools-test-ttc" => 2, "fonttools-test-ttc-v2" => 2,
                 "ttc-4members-shared" => 4, "woff2-collection-4members" => 4 }
    expected.each do |id, faces|
      doc = JSON.parse(File.read(described_class.golden_path("ci", id)))
      expect(doc["faces"]["ok"].map { |face| face["index"] }).to eq((0...faces).to_a)
    end
  end

  it "carries the face fact sections for every readable face" do
    doc = JSON.parse(File.read(described_class.golden_path("ci", "source-sans-3-vf-upright-ttf")))
    face = doc["faces"]["ok"].first
    expect(face.keys).to include("names", "traits", "kind", "group", "line_metrics",
                                 "vertical", "features", "coverage")
    expect(face["names"]["family"]).to eq("SourceSans3VF")
    expect(face["kind"]["format"]).to eq("variable")
    expect(face["features"]["stylistic_sets"]["1"]).to eq("Serifed I (▲ i)")
    names = doc["instance_postscript_names"]["ok"].first
    expect(names["named"].map { |n| n["name"] }).to include("SourceSans3VF-Regular")
    expect(names["axis_midpoints"].first["name"]).to eq("SourceSans3Upright_550wght")
  end

  it "serves through the resolved tier when one is forced" do
    selected = Fontisan::Engine.setup!.selection
    skip "no forced tier" if selected == :auto

    entries = described_class.entries("ci")
    ttf = described_class.font_path(entries.find { |e| e["id"] == "source-sans-3-regular-ttf" })
    Fontisan::Reference.facts(ttf)
    expect(Fontisan::Engine.served_by(:facts)).to eq(selected)

    vf = described_class.font_path(entries.find { |e| e["id"] == "source-sans-3-vf-upright-ttf" })
    Fontisan::Reference.instance_postscript_name(vf, coords: { "wght" => 550 })
    expect(Fontisan::Engine.served_by(:instance_postscript_name)).to eq(selected)
  end

  it "records unreadable formats as an error outcome" do
    doc = JSON.parse(File.read(described_class.golden_path("ci", "fonttools-test-t1-pfb")))
    expect(doc["faces"]["error"]["class"]).to eq("Fontisan::InvalidFontError")
    expect(doc).not_to have_key("instance_postscript_names")
  end

  it "finds no difference between the committed goldens and fresh output" do
    expect(described_class.verify(tier)).to eq([])
  end

  it "generates identical bytes twice" do
    first = described_class.generate(tier)
    second = described_class.generate(tier)
    expect(second).to eq(first)
  end

  it "does not depend on where the fonts live" do
    entry = described_class.entries("ci").find { |e| e["id"] == "source-sans-3-regular-ttf" }
    Dir.mktmpdir("elsewhere-42") do |dir|
      FileUtils.cp(described_class.font_path(entry), dir)
      moved = Fontisan::Reference.facts(File.join(dir, entry["file"])).map(&:data)
      golden = JSON.parse(File.read(described_class.golden_path("ci", entry["id"])))
      expect(golden["faces"]["ok"]).to eq(Fontisan::Reference.normalize(moved))
    end
  end

  it "fails when one byte of a golden changes" do
    Dir.mktmpdir("goldens") do |dir|
      FileUtils.cp_r(described_class.golden_dir("ci"), File.join(dir, "facts"))
      victim = File.join(dir, "facts", "fonttools-test-ttf.json")
      bytes = File.binread(victim)
      bytes.setbyte(bytes.index("\"schema\": 1") + 10, "2".ord)
      File.binwrite(victim, bytes)
      allow(described_class).to receive(:golden_dir).with("ci").and_return(File.join(dir, "facts"))
      allow(described_class).to receive(:golden_path).and_wrap_original do |_m, _tier, id|
        File.join(dir, "facts", "#{id}.json")
      end

      problems = described_class.verify("ci")
      expect(problems.size).to eq(1)
      expect(problems.first).to include("golden differs").and include("fonttools-test-ttf.json")
    end
  end
end
