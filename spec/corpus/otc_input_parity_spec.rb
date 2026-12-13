# frozen_string_literal: true

require "json"
require "tmpdir"
require "fileutils"
require_relative "support/corpus_paths"
require_relative "../../scripts/corpus/generate_scan_goldens"

# The cell's tier, read at load time and not in an example: the cells run
# these corpus specs in one invocation, and a sibling spec's `with_tier` ensure
# clears FONTISAN_ENGINE before this file's examples run.
OTC_INPUT_FORCED_TIER = ENV.fetch("FONTISAN_ENGINE", "auto").strip.downcase

# `.otc` input tier parity (#192 gap 7). The caller's `.otc` extension is the
# whole of the source-type decision — Ruby's `detect_collection_type` reads it,
# the tiers carry it to the engine in the op prefix — so under a forced tier
# every operation on an `.otc` path must equal the Ruby tier's outcome on the
# same path AND be served by the forced tier: a silent fall back to Ruby, or a
# tier that ignored the hint (a `ttc` repack, a `.ttf` member name), fails the
# cell. Runs in every parity cell, strict mode on.
#
# The corpus has no `.otc` font (its collections are `.ttc` and `.woff2`), so
# each collection is copied to an `.otc` path first: that copy is exactly the
# decision under test.
RSpec.describe ".otc input tier parity" do # rubocop:disable RSpec/SpecFilePathFormat
  let(:collections) do
    ScanGoldens.entries("ci").select { |entry| collection?(ScanGoldens.font_path(entry)) }
  end

  # Restores the cell's own selection on the way out: the examples read it to
  # know which tier they are asserting.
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

  def collection?(path)
    head = File.binread(path, 8).to_s
    head.start_with?("ttcf") || (head.start_with?("wOF2") && head.byteslice(4, 4) == "ttcf")
  rescue SystemCallError
    false
  end

  def woff2?(path)
    File.binread(path, 4).to_s == "wOF2"
  rescue SystemCallError
    false
  end

  def brotli?
    Fontisan::Utilities::BrotliWrapper.available?
  rescue StandardError, ScriptError
    false
  end

  # A WOFF2 the Ruby tier cannot decode (the java gem omits `brotli`): the gate
  # raises before any tier serves, so the Ruby tier's outcome is an error the
  # engine tier must NOT reproduce - the engine decodes the WOFF2 itself, which
  # is the one case where the tiers are allowed to differ.
  def unreadable_on_ruby?(path)
    woff2?(path) && !brotli?
  end

  def engaged?(outcome)
    outcome == :ok || !(outcome.is_a?(String) && outcome.include?("Woff2Unavailable"))
  end

  def outcome
    yield
    :ok
  rescue StandardError, ScriptError => e
    "#{e.class}: #{e.message}"
  end

  # The surfaces an `.otc` reaches, keyed by the operation the gate records.
  def surfaces(path)
    {
      read: -> { Fontisan::Reference.read(path, mode: :metadata, lazy: true) },
      audit: -> { Fontisan::Reference.audit(path, validate: true) },
      scan: -> { Fontisan::Reference.scan([path]) },
      glyph_ids: -> { Fontisan::Reference.glyph_ids(path, text: "AB") },
      outline_hashes: -> { Fontisan::Reference.outline_hashes(path, index: 0) },
      extract: lambda {
        out = Dir.mktmpdir("otc-parity")
        extracted = Fontisan::Reference.extract(path, index: 0, output_dir: out)
        [File.basename(extracted), Digest::SHA256.file(extracted).hexdigest]
      },
      # A same-type conversion copies the input, so the hint reaches the result
      # hash's source_format and nothing else.
      convert: lambda {
        out = File.join(Dir.mktmpdir("otc-parity"), "out.otc")
        result = Fontisan::Reference.convert(path, output: out, to: :otc)
        [result[:source_format], Digest::SHA256.file(out).hexdigest]
      },
    }.transform_values { |call| -> { outcome(&call) } }
  end

  # The tier that must serve +operation+: the forced tier for everything an
  # `.otc` reaches (a `ttcf` the engine reads itself), Ruby only where the
  # engine declines by design - an undetectable file, or a WOFF2 collection on
  # a platform whose Ruby tier cannot decode it (the gate fires before any tier
  # engages, and both tiers report the same error).
  def expected_tier(path, forced, operation)
    return forced unless forced == "auto"

    Fontisan::Engine.resolve(operation.to_sym, path).to_s
  rescue StandardError
    "ruby"
  end

  it "carries the hint: every surface equals the Ruby tier's, served by the forced tier" do
    forced = OTC_INPUT_FORCED_TIER
    skip "the cells force a tier (FONTISAN_ENGINE unset here)" if forced == "auto"
    expect(collections).not_to be_empty, "no collection in the ci corpus"

    collections.each do |entry|
      source = ScanGoldens.font_path(entry)
      Dir.mktmpdir("otc-input") do |dir|
        path = File.join(dir, "#{entry['id']}.otc")
        FileUtils.cp(source, path)
        unreadable = unreadable_on_ruby?(path)
        surfaces(path).each do |operation, call|
          expected = with_tier("ruby") { call.call }
          with_tier(forced) do
            got = call.call
            if unreadable && forced != "ruby"
              # The Ruby tier's answer is its own WOFF2 gate, not a parity
              # baseline: the engine tier must engage the file itself.
              expect(engaged?(got)).to be(true),
                                       "#{entry['id']} #{operation} under #{forced}: the engine tier must engage the WOFF2 " \
                                       "itself, got #{got.inspect}"
            else
              expect(got).to eq(expected),
                             "#{entry['id']} #{operation} under #{forced}: #{got.inspect} vs #{expected.inspect}"
            end
            # Under a forced Ruby tier the gate raises before anything serves,
            # so there is no served_by to assert for that file.
            next if unreadable

            served = Fontisan::Engine.served_by(operation).to_s
            expect(served).to eq(expected_tier(path, forced, operation)),
                              "#{entry['id']} #{operation} served_by #{served.inspect}, want " \
                              "#{expected_tier(path, forced, operation).inspect} (#{forced})"
          end
        end
      end
    end
  end

  it "is reported as an .otc source, and keeps the bytes of a same-type conversion" do
    forced = OTC_INPUT_FORCED_TIER
    skip "the cells force a tier (FONTISAN_ENGINE unset here)" if forced == "auto"

    # A WOFF2 collection repacks rather than copies, so the copy assertion is
    # for a `ttcf` source only.
    collections.reject { |entry| woff2?(ScanGoldens.font_path(entry)) }.each do |entry|
      Dir.mktmpdir("otc-hint") do |dir|
        path = File.join(dir, "hint.otc")
        FileUtils.cp(ScanGoldens.font_path(entry), path)
        out = File.join(dir, "out.otc")
        with_tier(forced) do
          result = Fontisan::Reference.convert(path, output: out, to: :otc)
          expect(result[:source_format]).to eq(:otc), "#{entry['id']} lost the .otc hint"
          expect(File.binread(out)).to eq(File.binread(path))
        end
      end
    end
  end
end
