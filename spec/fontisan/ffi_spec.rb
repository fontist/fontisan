# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

module FfiSpecAbi
  # A real ABI implementation (not a mock): it serves one canned result block
  # through the same C structs the engine writes, and records what the client
  # passed to it. The client calls these methods exactly as it calls the
  # loaded library's.
  class RecordingAbi
    attr_reader :observed, :result_freed, :out, :request

    def initialize(payload, magic: Fontisan::Ffi::Client::MAGIC)
      @payload = payload.b
      @message = FFI::MemoryPointer.new(:uint8, 1)
      @payload_memory = FFI::MemoryPointer.new(:uint8, [@payload.bytesize, 1].max)
      @payload_memory.put_bytes(0, @payload)
      @block = FFI::MemoryPointer.new(:uint8, Fontisan::Ffi::Client::Result.size)
      result = Fontisan::Ffi::Client::Result.new(@block)
      result[:header][:magic] = magic
      result[:header][:abi_version] = Fontisan::Ffi::Client::ABI_VERSION
      result[:header][:struct_size] = Fontisan::Ffi::Client::Result.size
      result[:header][:reserved] = 0
      result[:status] = Fontisan::Ffi::Client::OK
      result[:error][:code] = 0
      result[:error][:message] = @message
      result[:error][:message_len] = 0
      result[:payload] = @payload_memory
      result[:payload_len] = @payload.bytesize
      result[:error_kind] = 0
      result[:reserved] = 0
    end

    def block_address = @block.address

    def fontisan_abi_version = Fontisan::Ffi::Client::ABI_VERSION

    def fontisan_cdylib_engine_rev = Fontisan::Native::ENGINE_REV

    def fontisan_call(req, out)
      @request = req
      @out = out
      # The engine can be slow: force a full collection while it "reads" the
      # request (fontisan#214), then read the request and its input back
      # through a fresh view of the raw memory.
      GC.start
      Java::java.lang.System.gc if defined?(JRUBY_VERSION)
      view = Fontisan::Ffi::Client::Request.new(req.pointer)
      input_len = view[:input_len]
      @observed = {
        magic: view[:header][:magic], abi_version: view[:header][:abi_version],
        struct_size: view[:header][:struct_size], op: view[:op], flags: view[:flags],
        input_len: input_len, input: view[:input].read_bytes(input_len),
        autorelease: out.autorelease?
      }
      out.put_pointer(0, @block)
      Fontisan::Ffi::Client::OK
    end

    def fontisan_result_free(pointer)
      @result_freed = pointer.address
    end
  end
end

# The :ffi tier (fontisan#156 card 2d): the Rust engine's C ABI through the
# optional `ffi` gem. The parity examples need the built cdylib (point
# FONTISAN_CDYLIB at it, or `rake cdylib:build`) and are skipped, never
# passed, without it.
RSpec.describe Fontisan::Ffi do
  def self.root = File.expand_path("../..", __dir__)

  def self.fonts
    [
      "spec/fixtures/fonttools/Test*.{ttf,otf,ttc,woff,woff2,dfont}",
      "spec/fixtures/fonts/type1/{quicksand.pfb,matrix.pfa}",
      "corpus/derived/*.{ttf,ttc}",
    ].flat_map { |glob| Dir.glob(File.join(root, glob)) }
  end

  def fonts = self.class.fonts

  def type1_extensions = %w[.pfa .pfb]

  around do |example|
    saved = ENV.to_h.slice("FONTISAN_ENGINE", "FONTISAN_ENGINE_STRICT", "FONTISAN_CDYLIB")
    example.run
  ensure
    %w[FONTISAN_ENGINE FONTISAN_ENGINE_STRICT FONTISAN_CDYLIB].each { |k| ENV.delete(k) }
    ENV.update(saved)
    Fontisan::Engine.reset!
  end

  def tier(engine, strict: true)
    ENV["FONTISAN_ENGINE"] = engine
    ENV["FONTISAN_ENGINE_STRICT"] = strict ? "1" : nil
    Fontisan::Engine.reset!
  end

  # The result, or the exception class, message and cause chain.
  def outcome
    { ok: yield }
  rescue StandardError => e
    chain = []
    while e
      chain << [e.class.name, e.message]
      e = e.cause
    end
    { error: chain }
  end

  # Ruby's table_directory check raises ArgumentError on a bad table checksum
  # and reports a fatal issue; the engine reports the checksum mismatch. Not a
  # tier difference to hide: validate: true is left out for that one file until
  # the reference is triaged (reported on the card).
  def validate_modes(name)
    name == "malformed-bad-checksum.ttf" ? [false] : [false, true, :fontspector]
  end

  # A WOFF1 face reads as mode "metadata" from the engine and "full" from Ruby
  # when full is requested (goldens strip `mode`, so they do not see it);
  # reported on the card, compared here without that one key.
  def comparable(result, name)
    return result unless name.end_with?(".woff") && result[:ok].is_a?(Array)

    { ok: result[:ok].map { |row| row.is_a?(Hash) ? row.except("mode") : row } }
  end

  def built?
    Fontisan::Engine.reset!
    described_class.available?
  end

  describe "without a usable library" do
    it "is unavailable and serves from Ruby when the library path is wrong" do
      ENV["FONTISAN_CDYLIB"] = File.join(Dir.tmpdir, "no-such-fontisan-lib.so")
      tier("ffi", strict: false)
      font = fonts.first
      expect(described_class).not_to be_available
      expect(Fontisan::Reference.read(font)).not_to be_empty
      expect(Fontisan::Engine.served_by(:read)).to eq(:ruby)
    end

    it "makes strict mode raise at setup, not on first use" do
      ENV["FONTISAN_CDYLIB"] = File.join(Dir.tmpdir, "no-such-fontisan-lib.so")
      tier("ffi")
      expect { Fontisan::Reference.read(fonts.first) }
        .to raise_error(Fontisan::Engine::TierUnavailable, /ffi tier is not available/)
    end

    it "treats a library without the fontisan symbols as unavailable" do
      ENV["FONTISAN_CDYLIB"] = RbConfig::CONFIG["libdir"] + "/libruby.#{RbConfig::CONFIG['SOEXT']}"
      tier("ffi")
      expect(described_class).not_to be_available
    end

    it "treats an ABI mismatch as unavailable" do
      allow(Fontisan::Ffi::Client).to receive(:new).and_raise(Fontisan::Ffi::AbiMismatch, "ABI 2")
      tier("ffi", strict: false)
      expect(described_class).not_to be_available
    end
  end

  describe "the engine rev handshake" do
    before { require "fontisan/ffi/client" }

    def client_for(rev)
      lib = double("cdylib", fontisan_abi_version: Fontisan::Ffi::Client::ABI_VERSION)
      if rev == :missing
        allow(lib).to receive(:fontisan_cdylib_engine_rev).and_raise(FFI::NotFoundError.new("fontisan_cdylib_engine_rev", []))
      else
        allow(lib).to receive(:fontisan_cdylib_engine_rev).and_return(rev)
      end
      allow(Fontisan::Ffi::Client).to receive(:bind).and_return(lib)
      Fontisan::Ffi::Client.new("lib.so")
    end

    it "accepts a library built from the expected engine rev" do
      expect { client_for(Fontisan::Native::ENGINE_REV) }.not_to raise_error
    end

    it "rejects a library built from another engine rev" do
      expect { client_for("0" * 40) }.to raise_error(Fontisan::Ffi::AbiMismatch, /built from engine/)
    end

    it "rejects a library without the rev symbol (a stale build) as a LoadError" do
      expect { client_for(:missing) }.to raise_error(LoadError, /fontisan_cdylib_engine_rev/)
    end

    it "makes strict mode raise at setup for a stale library" do
      allow(Fontisan::Ffi::Client).to receive(:new).and_raise(LoadError, "fontisan_cdylib_engine_rev")
      tier("ffi")
      expect { Fontisan::Reference.read(fonts.first) }
        .to raise_error(Fontisan::Engine::TierUnavailable, /ffi tier is not available/)
    end
  end

  describe "the call's native memory (fontisan#214)" do
    before { require "fontisan/ffi/client" }

    let(:input) { (0...5000).map { |i| (i % 251).chr }.join.b }

    def recording_client(payload = "reply".b, magic: Fontisan::Ffi::Client::MAGIC)
      abi = FfiSpecAbi::RecordingAbi.new(payload, magic: magic)
      klass = Class.new(Fontisan::Ffi::Client) do
        define_singleton_method(:bind) { |_path| abi }
      end
      [klass.new("lib.so"), abi]
    end

    it "keeps the request struct and input buffer intact across a GC inside the call" do
      client, abi = recording_client
      reply = client.call(1, input, 2)

      expect(abi.observed).to include(
        magic: Fontisan::Ffi::Client::MAGIC,
        abi_version: Fontisan::Ffi::Client::ABI_VERSION,
        struct_size: Fontisan::Ffi::Client::Request.size,
        op: 1, flags: 2, input_len: input.bytesize, input: input
      )
      expect(reply.payload).to eq("reply")
      expect(abi.result_freed).to eq(abi.block_address)
    end

    it "owns the native buffers: autorelease off during the call, freed after it" do
      client, abi = recording_client
      client.call(1, input, 0)

      expect(abi.observed[:autorelease]).to be(false)
      if defined?(JRUBY_VERSION)
        # JRuby's freed pointer refuses access; on MRI free() is a no-op on
        # the view, so this half runs on the VM the bug was in.
        expect { abi.out.autorelease? }.to raise_error(RuntimeError, /freed/)
      end
    end

    it "rejects a result block whose header is not the ABI's, and frees it" do
      client, abi = recording_client(magic: 0)
      expect { client.call(1, input, 0) }.to raise_error(Fontisan::Error, /malformed result block/)
      expect(abi.result_freed).to eq(abi.block_address)
    end
  end

  describe "with the built library" do
    before do
      skip "cdylib not built (set FONTISAN_CDYLIB)" unless built?
    end

    it "lists the fixtures it compares" do
      expect(fonts.map { |f| File.extname(f) }).to include(*type1_extensions)
    end

    describe "parity with the Ruby tier" do
      fonts.each do |font|
        it "gives identical read, audit and scan results for #{File.basename(font)}" do
          name = File.basename(font)
          # Ruby's own detection decides: anything it does not recognise as
          # a font (matrix.pfa has no Type 1 header, the malformed fixtures
          # none at all) is handed to the Ruby tier. Type 1 is served through
          # every read-side op and scan since fontisan-rs#18.
          format = Fontisan::FontLoader.detect_format(font)
          served = lambda { |_operation|
            format.nil? ? :ruby : :ffi
          }
          calls = {
            read: [%i[metadata full].product([true, false]).map do |mode, lazy|
              -> { Fontisan::Reference.read(font, mode: mode, lazy: lazy) }
            end],
            audit: [validate_modes(name).map { |v| -> { Fontisan::Reference.audit(font, validate: v) } }],
            scan: [[-> { Fontisan::Reference.scan([font]) }]],
          }
          calls.each do |operation, (variants)|
            variants.each do |call|
              tier("ruby")
              expected = outcome(&call)
              tier("ffi")
              expect(comparable(outcome(&call), name)).to eq(comparable(expected, name)), "#{operation} on #{name}"
              expect(Fontisan::Engine.served_by(operation)).to eq(served.call(operation)), "#{operation} on #{name}"
            end
          end
        end
      end
    end

    it "serves facts and instance_postscript_name through the ABI like Ruby" do
      font = fonts.find { |f| f.end_with?("TestTTF.ttf") }
      vf = File.expand_path("../fixtures/fonts/MonaSansVF/MonaSansVF[wght,opsz].ttf", __dir__)
      tier("ruby")
      expected = {
        facts: Fontisan::Reference.facts(font),
        facts_vf: Fontisan::Reference.facts(vf),
        ps: Fontisan::Reference.instance_postscript_name(vf, coords: { "wght" => 550 }),
        ps_static: Fontisan::Reference.instance_postscript_name(font),
      }
      tier("ffi")
      expect(Fontisan::Reference.facts(font)).to eq(expected[:facts])
      expect(Fontisan::Engine.served_by(:facts)).to eq(:ffi)
      expect(Fontisan::Reference.facts(vf)).to eq(expected[:facts_vf])
      expect(Fontisan::Engine.served_by(:facts)).to eq(:ffi)
      expect(Fontisan::Reference.instance_postscript_name(vf, coords: { "wght" => 550 })).to eq(expected[:ps])
      expect(Fontisan::Engine.served_by(:instance_postscript_name)).to eq(:ffi)
      expect(Fontisan::Reference.instance_postscript_name(font)).to eq(expected[:ps_static])
      expect(Fontisan::Engine.served_by(:instance_postscript_name)).to eq(:ffi)
      expect(described_class.supports_options?(:instance_postscript_name, { coords: { "wght" => 550 } }, vf)).to be(true)
      expect(described_class.supports_options?(:instance_postscript_name, { coords: { "wght" => 550.1 } }, vf)).to be(false)
      expect(described_class.supports_options?(:facts, {}, vf)).to be(true)
    end

    it "gives identical audit_dir entries, tagging each by the tier that audited it" do
      dir = Dir.mktmpdir("ffi-audit-dir")
      fonts.each { |f| FileUtils.cp(f, dir) unless File.basename(f).match?(/\Amalformed-(truncated|bad-checksum)/) }
      tier("ruby")
      expected = outcome { Fontisan::Reference.audit_dir(dir, validate: true) }
      tier("ffi")
      expect(outcome { Fontisan::Reference.audit_dir(dir, validate: true) }).to eq(expected)
      # dfont is served since #192 gap 5; the PFB row is handed back to Ruby
      # (gap 4), while every other fixture audits through the tier.
      tagged = Fontisan::Engine.audit_dir(dir, validate: true).to_h { |e| [e.path, e.served_by] }
      expect(tagged.select { |_, t| t == "ruby" }.keys.map { |p| File.extname(p) }.uniq.sort)
        .to eq(%w[.pfb])
      expect(tagged.reject { |p, _| File.extname(p) == ".pfb" }.values.uniq).to eq(["ffi"])
    ensure
      FileUtils.rm_rf(dir)
    end

    it "serves a directory scan row-for-row like Ruby" do
      font = fonts.find { |f| f.end_with?("TestTTF.ttf") }
      tier("ruby")
      expected = Fontisan::Reference.scan([font])
      tier("ffi")
      rows = Fontisan::Engine.scan([font])
      expect(rows.map { |r| r.data.except("served_by") }).to eq(expected.map(&:data))
      expect(rows.map(&:served_by).uniq).to eq(["ffi"])
    end

    it "hands operations the ABI does not carry to Ruby" do
      tier("ffi")
      font = fonts.find { |f| f.end_with?("TestTTF.ttf") }
      Fontisan::Reference.outline_hashes(font)
      expect(Fontisan::Engine.served_by(:outline_hashes)).to eq(:ruby)
    end

    it "serves glyph_ids through the ABI with the Ruby tier's output" do
      ttf = fonts.find { |f| f.end_with?("TestTTF.ttf") }
      tier("ruby")
      expected = outcome { Fontisan::Reference.glyph_ids(ttf, text: "AB.") }
      tier("ffi")
      expect(outcome { Fontisan::Reference.glyph_ids(ttf, text: "AB.") }).to eq(expected)
      expect(Fontisan::Engine.served_by(:glyph_ids)).to eq(:ffi)
      expect(described_class.supports_options?(:glyph_ids, { profile: "web" }, ttf)).to be(false)
    end

    it "raises glyph_ids' none-of-the-characters error through the ABI, like Ruby" do
      ttf = fonts.find { |f| f.end_with?("TestTTF.ttf") }
      tier("ruby")
      expect { Fontisan::Reference.glyph_ids(ttf, text: "\u{1F680}") }
        .to raise_error(Fontisan::Error, /None of the requested characters/)
      tier("ffi")
      expect { Fontisan::Reference.glyph_ids(ttf, text: "\u{1F680}") }
        .to raise_error(Fontisan::Error, /None of the requested characters/)
      expect(Fontisan::Engine.served_by(:glyph_ids)).to eq(:ffi)
    end

    it "decodes batch rows once into plain Ruby objects" do
      tier("ffi")
      rows = Fontisan::Reference.read(fonts.find { |f| f.end_with?("TestTTC.ttc") })
      expect(rows.size).to be > 1
      expect(rows).to all(be_a(Fontisan::Reference::ReadFace))
    end

    it "keeps running Ruby threads while a call is in flight" do
      tier("ffi")
      font = fonts.find { |f| f.end_with?("TestTTF.ttf") }
      results = Array.new(4) { Thread.new { Fontisan::Reference.read(font) } }.map(&:value)
      expect(results.uniq.size).to eq(1)
    end
  end

  describe "the engine's own source" do
    it "loads the ffi gem only from the client file" do
      lib = File.expand_path("../../lib", __dir__)
      offenders = Dir.glob("#{lib}/**/*.rb").select { |f| File.read(f).match?(/^\s*require ["']ffi["']/) }
      expect(offenders.map { |f| f.delete_prefix("#{lib}/") }).to eq(["fontisan/ffi/client.rb"])
    end
  end
end
