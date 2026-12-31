# frozen_string_literal: true

require "json"
require "tmpdir"
require_relative "support/corpus_paths"
require_relative "../../scripts/corpus/generate_scan_goldens"

# The cell's tier, read at load time (see otc_input_parity_spec: a sibling
# spec's `with_tier` ensure clears FONTISAN_ENGINE before this file's examples
# run).
CONVERT_PARITY_FORCED_TIER = ENV.fetch("FONTISAN_ENGINE", "auto").strip.downcase

# convert tier parity for the surfaces fontist/fontisan#192 closes:
#
#   * WOFF encode: byte-identical to the Ruby tier's libz output on every
#     ci-tier single font (the engine's pure-Rust port of zlib 1.3.1's
#     deflate); a WOFF2 source, which a brotli-less JRuby cannot decode in
#     Ruby, is served by the engine alone.
#   * single font -> collection target (`ttc`, `otc`, `dfont`): the same error
#     class and message as Ruby, raised by the forced tier.
#   * dfont source: the same outcome as Ruby for every target.
#   * collection source -> `dfont`: byte-identical output and result to Ruby.
#
# Runs in every parity cell, strict mode on.
RSpec.describe "convert tier parity (#192)" do # rubocop:disable RSpec/SpecFilePathFormat
  let(:entries) { ScanGoldens.entries("ci") }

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

  def dfont?(path)
    Fontisan::FontLoader.detect_format(path) == :dfont
  rescue StandardError
    false
  end

  # What a convert call produces: the output bytes on success, or
  # "Class: message" on failure (the result hash is compared separately).
  def convert_outcome(path, target, out_dir)
    out = File.join(out_dir, "out.#{target}")
    result = Fontisan::Reference.convert(path, to: target, output: out, timestamp: 1_735_689_600)
    [File.binread(out), result.data.except(:output_path), :ok]
  rescue StandardError, ScriptError => e
    ["#{e.class.name}: #{e.message}", nil, :error]
  end

  it "serves the WOFF encode byte-identically on every ci-tier single font" do
    forced = CONVERT_PARITY_FORCED_TIER
    skip "the cells force a tier (FONTISAN_ENGINE unset here)" if forced == "auto"

    entries.each do |entry|
      path = ScanGoldens.font_path(entry)
      next if collection?(path) || dfont?(path) || Fontisan::FontLoader.detect_format(path).nil?

      # A brotli-less platform's Ruby tier cannot decode a WOFF2 source: only
      # the engine reaches it, and only under an engine tier.
      if woff2?(path) && !brotli?
        next if forced == "ruby"

        with_tier(forced) do
          Dir.mktmpdir do |dir|
            bytes, _data, status = convert_outcome(path, :woff, dir)
            expect(status).to eq(:ok), "#{entry['id']} woff under #{forced}: #{bytes}"
            expect(bytes.byteslice(0, 4)).to eq("wOFF")
            expect(Fontisan::Engine.served_by(:convert).to_s).to eq(forced)
          end
        end
        next
      end

      expected = with_tier("ruby") do
        Dir.mktmpdir { |dir| convert_outcome(path, :woff, dir) }
      end
      with_tier(forced) do
        Dir.mktmpdir do |dir|
          got = convert_outcome(path, :woff, dir)
          expect(got).to eq(expected), "#{entry['id']} woff under #{forced} differs from Ruby"
          served = Fontisan::Engine.served_by(:convert).to_s
          expect(served).to eq(forced), "#{entry['id']} woff served_by #{served.inspect}"
        end
      end
    end
  end

  it "serves a single font to a collection target with Ruby's error" do
    forced = CONVERT_PARITY_FORCED_TIER
    skip "the cells force a tier (FONTISAN_ENGINE unset here)" if forced == "auto"

    entries.each do |entry|
      path = ScanGoldens.font_path(entry)
      next if collection?(path) || dfont?(path) || Fontisan::FontLoader.detect_format(path).nil?
      # The Ruby tier cannot decode a WOFF2 on a brotli-less platform, so
      # those sources have no Ruby baseline to match there.
      next if woff2?(path) && !brotli?

      %i[ttc otc dfont].each do |to|
        expected = with_tier("ruby") do
          Dir.mktmpdir { |dir| convert_outcome(path, to, dir) }
        end
        with_tier(forced) do
          Dir.mktmpdir do |dir|
            got = convert_outcome(path, to, dir)
            expect(got[0]).to eq(expected[0]),
                              "#{entry['id']} -> #{to} under #{forced}: #{got[0].inspect} vs #{expected[0].inspect}"
            expect(got[2]).to eq(:error)
            expect(Fontisan::Engine.served_by(:convert).to_s).to eq(forced),
                                                                 "#{entry['id']} -> #{to} served_by #{Fontisan::Engine.served_by(:convert).inspect}"
          end
        end
      end
    end
  end

  it "serves a dfont source's convert outcomes as Ruby raises them" do
    forced = CONVERT_PARITY_FORCED_TIER
    skip "the cells force a tier (FONTISAN_ENGINE unset here)" if forced == "auto"

    dfonts = entries.select { |entry| dfont?(ScanGoldens.font_path(entry)) }
    expect(dfonts).not_to be_empty, "no dfont in the ci corpus"
    dfonts.each do |entry|
      path = ScanGoldens.font_path(entry)
      %i[ttf otf woff woff2 svg type1 ttc otc dfont].each do |to|
        expected = with_tier("ruby") do
          Dir.mktmpdir { |dir| convert_outcome(path, to, dir) }
        end
        with_tier(forced) do
          Dir.mktmpdir do |dir|
            got = convert_outcome(path, to, dir)
            expect(got[0]).to eq(expected[0]), "#{entry['id']} -> #{to} under #{forced}"
            expect(got[2]).to eq(:error)
            expect(Fontisan::Engine.served_by(:convert).to_s).to eq(forced)
          end
        end
      end
    end
  end

  it "converts a collection to dfont byte-identically to Ruby" do
    forced = CONVERT_PARITY_FORCED_TIER
    skip "the cells force a tier (FONTISAN_ENGINE unset here)" if forced == "auto"

    collections = entries.select { |entry| collection?(ScanGoldens.font_path(entry)) }
    expect(collections).not_to be_empty, "no collection in the ci corpus"
    collections.each do |entry|
      path = ScanGoldens.font_path(entry)
      if woff2?(path) && !brotli?
        next if forced == "ruby"

        with_tier(forced) do
          Dir.mktmpdir do |dir|
            bytes, _data, status = convert_outcome(path, :dfont, dir)
            expect(status).to eq(:ok), "#{entry['id']} dfont under #{forced}: #{bytes}"
            expect(Fontisan::Engine.served_by(:convert).to_s).to eq(forced)
          end
        end
        next
      end

      expected = with_tier("ruby") do
        Dir.mktmpdir { |dir| convert_outcome(path, :dfont, dir) }
      end
      with_tier(forced) do
        Dir.mktmpdir do |dir|
          got = convert_outcome(path, :dfont, dir)
          expect(got).to eq(expected), "#{entry['id']} -> dfont under #{forced} differs from Ruby"
          expect(Fontisan::Engine.served_by(:convert).to_s).to eq(forced)
        end
      end
    end
  end
end
