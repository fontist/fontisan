# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"

# An `.otc` *input* through the engine tiers (#192 gap 7). The whole of the
# caller's source decision is the path's `.otc` extension - Ruby's
# `detect_collection_type` reads it, the tiers carry it to the engine in the op
# prefix (`ByteOps::SOURCE_HINT_CODES`) - so every operation is compared
# against the Ruby tier on the same `.otc` path, and must be served by the
# selected tier: nothing here may fall back to Ruby.
#
# Needs the built extension (`bundle exec rake compile`) and, for ffi, the
# built library (`rake cdylib:build`, FONTISAN_CDYLIB); a missing tier skips
# the examples (the tier jobs build it).
RSpec.describe "an .otc input through the engine tiers" do
  let(:fixtures) { File.expand_path("../fixtures", __dir__) }
  let(:ttc) { File.join(fixtures, "fonttools", "TestTTC.ttc") }
  let(:otc) { File.join(fixtures, "local", "TestOTC.otc") }
  let(:probe_text) { "AB" }
  let(:stamp) { 1_735_689_600 }

  def with_engine(selection, strict: true)
    saved = ENV.to_h.slice("FONTISAN_ENGINE", "FONTISAN_ENGINE_STRICT")
    ENV["FONTISAN_ENGINE"] = selection
    ENV["FONTISAN_ENGINE_STRICT"] = strict ? "1" : nil
    Fontisan::Engine.reset!
    yield
  ensure
    ENV.delete("FONTISAN_ENGINE")
    ENV.delete("FONTISAN_ENGINE_STRICT")
    ENV.update(saved)
    Fontisan::Engine.reset!
  end

  def ruby(&) = with_engine("ruby", strict: false, &)

  describe "the committed fixture" do
    it "is what the Ruby tier produces from the fonttools TTC, so it cannot drift" do
      Dir.mktmpdir do |dir|
        regenerated = File.join(dir, "TestOTC.otc")
        ruby do
          Fontisan::Reference.convert(ttc, output: regenerated, to: :otc)
          expect(Fontisan::Engine.served_by(:convert)).to eq(:ruby)
        end
        expect(File.binread(regenerated)).to eq(File.binread(otc))
      end
    end

    it "detects as a collection whose source type the extension decides" do
      expect(File.binread(otc, 4)).to eq("ttcf")
      expect(Fontisan::FontLoader.detect_format(otc)).to eq(:ttc)
      expect(File.extname(otc)).to eq(".otc")
    end
  end

  { native: Fontisan::Native, ffi: Fontisan::Ffi }.each do |name, mod|
    describe "the #{name} tier" do
      let(:tier_name) { name.to_s }
      let(:tier_module) { mod }

      before { skip "#{tier_name} tier not built (rake compile / rake cdylib:build)" unless tier_module.available? }

      def tier(&) = with_engine(tier_name, &)

      # One entry per surface: the call that produces its value. A surface that
      # raises compares its error instead (the collection's face 0 maps almost
      # nothing, so the glyph_ids probe raises on both tiers).
      def surfaces(path)
        {
          read_metadata: -> { Fontisan::Reference.read(path, mode: :metadata, lazy: true) },
          read_full: -> { Fontisan::Reference.read(path, mode: :full, lazy: false) },
          audit: -> { Fontisan::Reference.audit(path, validate: true) },
          audit_dir: -> { Fontisan::Reference.audit_dir(File.dirname(path), validate: false) },
          scan: -> { Fontisan::Reference.scan([path]) },
          extract: lambda {
            # A fresh directory per call: the two tiers must not read each
            # other's output.
            out = Dir.mktmpdir("otc-extract")
            extracted = Fontisan::Reference.extract(path, index: 1, output_dir: out)
            [File.basename(extracted), Digest::SHA256.file(extracted).hexdigest]
          },
          glyph_ids: -> { Fontisan::Reference.glyph_ids(path, text: probe_text) },
          outline_hashes: -> { Fontisan::Reference.outline_hashes(path, index: 0) },
        }.transform_values { |call| -> { outcome(&call) } }
      end

      def outcome
        yield
      rescue StandardError, ScriptError => e
        "#{e.class}: #{e.message}"
      end

      def served_by(operation)
        case operation
        when :read_metadata, :read_full then Fontisan::Engine.served_by(:read)
        else Fontisan::Engine.served_by(operation)
        end
      end

      it "serves every read-side surface itself, with the Ruby tier's value" do
        Dir.mktmpdir do |dir|
          # The fixture directory holds other files; audit_dir on a copy keeps
          # the comparison to the .otc alone.
          copy = File.join(dir, "TestOTC.otc")
          FileUtils.cp(otc, copy)
          surfaces(copy).each do |operation, call|
            expected = with_engine("ruby", strict: false) { call.call }
            # served_by is read inside the block: with_engine's ensure resets
            # the engine, which forgets the recorded tier.
            got = tier { [call.call, served_by(operation)] }
            expect(got.last).to eq(name), "#{operation} fell back to Ruby"
            expect(got.first).to eq(expected), "#{operation} differs from the Ruby tier"
          end
        end
      end

      it "reports the collection as an .otc and copies it on a same-type convert" do
        Dir.mktmpdir do |dir|
          output = File.join(dir, "out.otc")
          tier do
            result = Fontisan::Reference.convert(otc, output: output, to: :otc)
            expect(Fontisan::Engine.served_by(:convert)).to eq(name)
            expect(result[:source_format]).to eq(:otc)
            expect(result[:target_format]).to eq(:otc)
            expect(result[:num_fonts]).to eq(2)
          end
          expect(File.binread(output)).to eq(File.binread(otc))
        end
      end

      it "matches the Ruby tier byte for byte on the other collection targets" do
        Dir.mktmpdir do |dir|
          %i[ttc woff2].each do |target|
            engine = File.join(dir, "engine.#{target}")
            reference = File.join(dir, "ruby.#{target}")
            # A fixed timestamp: a WOFF2 encode stamps head.modified, and two
            # runs a moment apart would differ for that reason alone.
            tier do
              Fontisan::Reference.convert(otc, output: engine, to: target, timestamp: stamp)
              expect(Fontisan::Engine.served_by(:convert)).to eq(name)
            end
            ruby { Fontisan::Reference.convert(otc, output: reference, to: target, timestamp: stamp) }
            expect(File.binread(engine)).to eq(File.binread(reference)), "#{otc} to #{target} differs"
          end
        end
      end

      it "keeps the .ttc decision apart from the .otc one" do
        Dir.mktmpdir do |dir|
          tier do
            as_ttc = Fontisan::Reference.convert(ttc, output: File.join(dir, "a.otc"), to: :otc)
            expect(as_ttc[:source_format]).to eq(:ttc)
            as_otc = Fontisan::Reference.convert(otc, output: File.join(dir, "b.otc"), to: :otc)
            expect(as_otc[:source_format]).to eq(:otc)
            expect(File.binread(File.join(dir, "b.otc"))).to eq(File.binread(otc))
            expect(File.binread(File.join(dir, "a.otc"))).not_to eq(File.binread(ttc))
          end
        end
      end
    end
  end
end
