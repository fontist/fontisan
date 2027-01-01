# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path("../../lib", __dir__))
require "fontisan"
require "json"
require "fileutils"

# Face facts goldens for the reference corpus (fontist/fontisan#576).
#
# One JSON file per manifest row, written from Fontisan::Reference.facts and
# Fontisan::Reference.instance_postscript_name with the path reduced to a
# basename:
#
#   corpus/goldens/facts/<id>.json         ci tier, committed
#   corpus/goldens/facts-large/<id>.json   large tier, generated in CI (nightly)
module FactsGoldens
  ROOT = File.expand_path("../..", __dir__)
  MANIFEST = File.join(ROOT, "corpus", "manifest.json")
  GOLDEN_DIRS = { "ci" => "facts", "large" => "facts-large" }.freeze
  MALFORMED = /\Amalformed-/
  SCHEMA = 1

  module_function

  def manifest
    JSON.parse(File.read(MANIFEST)).fetch("fonts")
  end

  def entries(tier)
    manifest.select { |f| f["tier"] == tier && !f["id"].match?(MALFORMED) }
      .sort_by { |f| f["id"] }
  end

  def font_path(entry)
    dir = entry["type"] == "derived" ? "derived" : File.join("fonts", entry["id"])
    File.join(ROOT, "corpus", dir, entry["file"])
  end

  def golden_dir(tier)
    File.join(ROOT, "corpus", "goldens", GOLDEN_DIRS.fetch(tier))
  end

  def golden_path(tier, id)
    File.join(golden_dir(tier), "#{id}.json")
  end

  # The TN 5902 instance PostScript names for every variable face: the default
  # point, each named instance, and each axis midpoint. Argument coordinates
  # come from the font's own fvar table, so the golden holds no floats.
  def instance_postscript_names(path)
    count = Fontisan::FontLoader.collection?(path) ? Fontisan::FontLoader.load_collection(path).num_fonts : 1
    Array.new(count) do |index|
      font = Fontisan::FontLoader.load(path, font_index: index, mode: :full, lazy: true)
      begin
        next nil unless font.has_table?("fvar")

        fvar = font.table("fvar")
        axes = fvar.axes
        next nil if axes.empty?

        named = fvar.instances.each_with_index.filter_map do |instance, i|
          next nil unless instance

          coords = axes.each_with_index.to_h do |axis, ai|
            [axis.axis_tag, instance[:coordinates][ai]]
          end
          {
            index: i,
            name_id: instance[:name_id],
            name: Fontisan::Face.instance_postscript_name(font, coords),
          }
        end
        midpoints = axes.map do |axis|
          mid = (axis.min_value + axis.max_value) / 2.0
          {
            tag: axis.axis_tag,
            name: Fontisan::Face.instance_postscript_name(font, { axis.axis_tag => mid }),
          }
        end
        {
          index: index,
          default: Fontisan::Face.instance_postscript_name(font, {}),
          named: named,
          axis_midpoints: midpoints,
        }
      ensure
        font.close if font.respond_to?(:close)
      end
    end.compact
  end

  # The error as data: class and message with the path reduced to a basename.
  def outcome(path)
    { "ok" => yield }
  rescue StandardError => e
    msg = e.message.gsub(path, File.basename(path)).gsub("#{File.dirname(path)}/", "")
    { "error" => { "class" => e.class.name, "message" => msg } }
  end

  def golden(entry)
    path = font_path(entry)
    doc = {
      "schema" => SCHEMA,
      "id" => entry["id"],
      "file" => entry["file"],
      "tier" => entry["tier"],
      "font_sha256" => entry.fetch("sha256"),
      "comparison_class" => "exact",
    }
    facts = outcome(path) { Fontisan::Reference.facts(path).map(&:data) }
    doc["faces"] = facts
    doc["instance_postscript_names"] = outcome(path) { instance_postscript_names(path) } if facts.key?("ok")
    Fontisan::Reference.canonical_json(doc)
  end

  def generate(tier)
    bad = %w[FONTISAN_MODE FONTISAN_LAZY].select { |k| ENV.key?(k) }
    raise "unset #{bad.join(', ')} before generating goldens" unless bad.empty?

    entries(tier).to_h { |e| [golden_path(tier, e["id"]), golden(e)] }
  end

  def write(tier)
    out = generate(tier)
    FileUtils.mkdir_p(golden_dir(tier))
    out.each { |path, bytes| File.binwrite(path, bytes) }
    out.size
  end

  # Compare fresh output with the committed goldens. Returns problem strings.
  def verify(tier)
    fresh = generate(tier)
    problems = fresh.filter_map do |path, bytes|
      rel = path.delete_prefix("#{ROOT}/")
      if !File.exist?(path)
        "missing golden #{rel}"
      elsif File.binread(path).force_encoding(bytes.encoding) != bytes
        "golden differs #{rel}"
      end
    end
    problems + stale(tier, fresh.keys)
  end

  def stale(tier, expected)
    Dir.glob(File.join(golden_dir(tier), "*.json")).reject { |p| expected.include?(p) }
      .map { |p| "stale golden #{p.delete_prefix("#{ROOT}/")} (no manifest font)" }
  end
end

if $PROGRAM_NAME == __FILE__
  tier = ARGV.fetch(0, "ci")
  puts "wrote #{FactsGoldens.write(tier)} facts goldens (tier #{tier})"
end
