# frozen_string_literal: true

require "json"
require "tmpdir"
require "digest"
require_relative "support/corpus_paths"

# The cell's tier, read at load time and not in an example: the cells run
# these corpus specs in one invocation, and a sibling spec's `with_tier` ensure
# clears FONTISAN_ENGINE before this file's examples run.
TYPE1_TARGET_FORCED_TIER = ENV.fetch("FONTISAN_ENGINE", "auto").strip.downcase

# `type1` target tier parity (#192 gap 4, stage 2). Every ci-tier font that has
# a committed `format:type1` golden case converts under the forced tier and
# must reproduce the golden's bytes — the goldens are the Ruby tier's, so this
# is byte-identity against the reference tier — and must be served by the
# expected tier: the forced tier for a glyf source, Ruby for a CFF source,
# whose `hsbw` widths the engine's CFF walk does not reproduce (ByteOps
# `convert_options?`). Runs in every parity cell, strict mode on, so a byte
# difference or a silent fall back to Ruby fails the cell.
RSpec.describe "type1 target tier parity" do # rubocop:disable RSpec/SpecFilePathFormat
  let(:cases) do
    Dir.glob(File.join(CorpusPaths::ROOT, "corpus", "goldens", "convert", "*.json")).to_h { |f| [File.basename(f, ".json"), JSON.parse(File.read(f))] }
      .filter_map do |id, golden|
      case_data = golden["cases"]["format:type1"]
      [id, case_data] if case_data && case_data["outcome"] == "ok"
    end.to_h
  end

  def with_tier(name)
    saved = ENV.to_h.slice("FONTISAN_ENGINE", "FONTISAN_ENGINE_STRICT")
    ENV["FONTISAN_ENGINE"] = name
    Fontisan::Engine.reset!
    yield
  ensure
    ENV.delete("FONTISAN_ENGINE")
    ENV.delete("FONTISAN_ENGINE_STRICT")
    ENV.update(saved)
    Fontisan::Engine.reset!
  end

  # CFF outlines in the table directory: the sources the type1 target keeps
  # with Ruby, by the same rule the gate applies.
  def cff_source?(path)
    header = File.binread(path, 12)
    count = header.byteslice(4, 2).unpack1("n")
    directory = File.binread(path, count * 16, 12)
    (0...count).any? { |i| %w[CFF\  CFF2].include?(directory.byteslice(i * 16, 4)) }
  rescue SystemCallError, NoMethodError, RangeError
    true
  end

  def expected_tier(path, forced)
    return "ruby" if cff_source?(path)
    return forced unless forced == "auto"

    Fontisan::Engine.resolve(:convert, path, to: :type1, output: "#{path}.pfb").to_s
  rescue StandardError
    "ruby"
  end

  it "has the goldens this spec reads" do
    expect(cases.keys).to include("fonttools-test-ttf", "fonttools-test-otf", "mona-sans-vf-all-axes")
  end

  it "reproduces every committed format:type1 golden, served by the expected tier" do
    forced = TYPE1_TARGET_FORCED_TIER
    skip "the cells force a tier (FONTISAN_ENGINE unset here)" if forced == "auto"

    cases.each do |id, case_data|
      path = CorpusPaths.path(id)
      Dir.mktmpdir("type1-parity") do |dir|
        output = File.join(dir, "out.pfb")
        with_tier(forced) do
          Fontisan::Reference.convert(path, output: output, to: :type1)
          served = Fontisan::Engine.served_by(:convert).to_s
          expect(served).to eq(expected_tier(path, forced)),
                            "#{id} served_by #{served.inspect}, want #{expected_tier(path, forced).inspect} " \
                            "(#{forced}; CFF source #{cff_source?(path)})"
        end
        expect(File.size(output)).to eq(case_data.dig("output", "size")), "#{id}: size"
        expect(Digest::SHA256.file(output).hexdigest).to eq(case_data.dig("output", "sha256")),
                                                         "#{id}: bytes differ under #{forced}"
      end
    end
  end
end
