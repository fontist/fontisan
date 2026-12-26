# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "digest"

# The Ruby tier runs inside non-main Ractors: font loading (BinData), the
# validation runner (lutaml-model profiles), the reference facade and the
# engine gate must not touch main-Ractor class/module state.
RSpec.describe "Ractor support" do
  before do
    unless defined?(Ractor) && Ractor.respond_to?(:main)
      skip "Ractor is not available on this Ruby"
    end
  end

  let(:ttf) { File.join(FIXTURES_DIR, "fonttools", "TestTTF.ttf") }
  let(:otf) { File.join(FIXTURES_DIR, "fonttools", "TestOTF.otf") }
  let(:invalid_font) do
    File.expand_path("../../corpus/derived/quirk-empty-name-table.ttf", __dir__)
  end

  around do |example|
    experimental = Warning.respond_to?(:[]=)
    previous = Warning[:experimental] if experimental
    Warning[:experimental] = false if experimental
    Fontisan::Engine.reset!
    example.run
  ensure
    Warning[:experimental] = previous if experimental
    Fontisan::Engine.reset!
  end

  def ractor_value(ractor)
    Ractor.method_defined?(:value) ? ractor.value : ractor.take
  end

  def validate_shape(report)
    [report.valid?, report.status,
     report.issues.map { |i| [i.severity, i.category, i.message, i.location] }]
  end

  it "computes ConversionOptions.generating_options in a Ractor" do
    got = ractor_value(Ractor.new do
      Fontisan::ConversionOptions.generating_options
    end)

    expect(got).to include(:hinting_mode, :write_pfm)
    expect(got).to all(be_a(Symbol))
  end

  it "reports Native and Ffi probes unavailable in a Ractor" do
    got = ractor_value(Ractor.new do
      [Fontisan::Native.available?, Fontisan::Ffi.available?]
    end)

    expect(got).to eq([false, false])
  end

  it "delegates BasePrimitive methods in a fresh Ractor" do
    got = ractor_value(Ractor.new do
      BinData::Uint16be.new(300).clamp(0, 255)
    end)

    expect(got).to eq(255)
  end

  it "defines BinData integer classes before a Ractor names them" do
    got = ractor_value(Ractor.new do
      BinData::Uint40le.new(5).clamp(0, 10)
    end)

    expect(got).to eq(5)
  end

  it "loads table instances without per-object singleton methods" do
    font = Fontisan::FontLoader.load(ttf, mode: :metadata, lazy: true)

    begin
      expect(font.table("name").singleton_methods).to be_empty
      expect(font.table("OS/2").singleton_methods).to be_empty
    ensure
      font.close if font.respond_to?(:close)
    end
  end

  it "refuses Native and Ffi resets in a Ractor" do
    got = ractor_value(Ractor.new do
      [Fontisan::Native, Fontisan::Ffi].map do |tier|
        tier.reset!
        nil
      rescue StandardError => e
        [e.class.name, e.message]
      end
    end)

    expect(got.map { |error| error[0] }).to eq(%w[Fontisan::Error Fontisan::Error])
    expect(got.map { |error| error[1] }).to all(include("main Ractor"))
  end

  it "refuses Engine tier registration in a Ractor" do
    got = ractor_value(Ractor.new do
      %i[install register register_tier].map do |operation|
        case operation
        when :install then Fontisan::Engine.install(Fontisan::Reference)
        when :register then Fontisan::Engine.register(:native, Fontisan::Native)
        when :register_tier then Fontisan::Engine.register_tier(:native, Fontisan::Native)
        end
        nil
      rescue StandardError => e
        [e.class.name, e.message]
      end
    end)

    expect(got.map { |error| error[0] }).to all(eq("Fontisan::Error"))
    expect(got.map { |error| error[1] }).to all(include("main Ractor"))
  end

  it "loads and reads a font with FontLoader inside a Ractor" do
    expected = begin
      main_font = Fontisan::FontLoader.load(ttf, mode: :metadata)
      main_head = main_font.table("head")
      main_maxp = main_font.table("maxp")
      main_name = main_font.table("name")
      [main_head.units_per_em, main_maxp.num_glyphs, main_name.english_name(1)]
    end
    got = ractor_value(Ractor.new(ttf) do |path|
      ractor_font = Fontisan::FontLoader.load(path, mode: :metadata)
      ractor_head = ractor_font.table("head")
      ractor_maxp = ractor_font.table("maxp")
      ractor_name = ractor_font.table("name")
      [ractor_head.units_per_em, ractor_maxp.num_glyphs, ractor_name.english_name(1)]
    end)
    expect(got).to eq(expected)
  end

  it "builds Fontisan.info in a Ractor" do
    expected = begin
      main_info = Fontisan.info(ttf)
      [main_info.family_name, main_info.subfamily_name, main_info.postscript_name,
       main_info.font_format]
    end
    got = ractor_value(Ractor.new(ttf) do |path|
      ractor_info = Fontisan.info(path)
      [ractor_info.family_name, ractor_info.subfamily_name, ractor_info.postscript_name,
       ractor_info.font_format]
    end)
    expect(got).to eq(expected)
  end

  it "runs Fontisan.validate in a Ractor, including a failing profile" do
    [ttf, otf, invalid_font].each do |path|
      expected = validate_shape(Fontisan.validate(path))
      got = ractor_value(Ractor.new(path.freeze) do |p|
        r = Fontisan.validate(p)
        [r.valid?, r.status,
         r.issues.map { |i| [i.severity, i.category, i.message, i.location] }]
      end)
      expect(got).to eq(expected), path
    end
  end

  it "runs Reference.read, scan, audit and audit_dir in a Ractor with the same canonical output" do
    expected_read = Fontisan::Reference.canonical_json(Fontisan::Reference.read(ttf))
    got_read = ractor_value(Ractor.new(ttf) do |path|
      Fontisan::Reference.canonical_json(Fontisan::Reference.read(path))
    end)
    expect(got_read).to eq(expected_read)

    expected_scan = Fontisan::Reference.canonical_json(Fontisan::Reference.scan([ttf]))
    got_scan = ractor_value(Ractor.new(ttf) do |path|
      Fontisan::Reference.canonical_json(Fontisan::Reference.scan([path]))
    end)
    expect(got_scan).to eq(expected_scan)

    expected_audit = Fontisan::Reference.canonical_json(
      Fontisan::Reference.audit(ttf, validate: true),
    )
    got_audit = ractor_value(Ractor.new(ttf) do |path|
      Fontisan::Reference.canonical_json(
        Fontisan::Reference.audit(path, validate: true),
      )
    end)
    expect(got_audit).to eq(expected_audit)

    dir = File.dirname(ttf).freeze
    expected_dir = Fontisan::Reference.canonical_json(
      Fontisan::Reference.audit_dir(dir, validate: true),
    )
    got_dir = ractor_value(Ractor.new(dir) do |d|
      Fontisan::Reference.canonical_json(
        Fontisan::Reference.audit_dir(d, validate: true),
      )
    end)
    expect(got_dir).to eq(expected_dir)
  end

  it "converts to WOFF2 in a Ractor byte-for-byte like the main Ractor" do
    Dir.mktmpdir("fontisan-ractor") do |dir|
      main_out = File.join(dir, "main.woff2").freeze
      ractor_out = File.join(dir, "ractor.woff2").freeze
      # WOFF2 stamps head.modified with the clock unless a timestamp is
      # given: pin it so the two conversions agree across a second tick.
      stamp = 0
      Fontisan::Reference.convert(
        ttf, to: :woff2, output: main_out, timestamp: stamp
      )
      got = ractor_value(Ractor.new(ttf, ractor_out, stamp) do |path, output, ts|
        Fontisan::Reference.convert(
          path, to: :woff2, output: output, timestamp: ts
        )
        Digest::SHA256.file(output).hexdigest
      end)
      expect(got).to eq(Digest::SHA256.file(main_out).hexdigest)
    end
  end

  it "keeps Engine state Ractor-local and serves the Ruby tier" do
    served, counters = ractor_value(Ractor.new(ttf) do |path|
      Fontisan::Reference.scan([path])
      counts = Fontisan::Engine.counters.transform_values do |operations|
        operations.to_h { |op, n| [op, n] }
      end
      [Fontisan::Engine.served_by(:scan), counts]
    end)
    expect(served).to eq(:ruby)
    expect(counters).to eq(ruby: { scan: 1 })
    expect(Fontisan::Engine.served_by(:scan)).to be_nil
  end

  it "runs several validate calls concurrently in Ractors" do
    paths = [ttf, otf, invalid_font]
    expected = paths.map { |p| validate_shape(Fontisan.validate(p)) }
    ractors = paths.map do |p|
      Ractor.new(p.freeze) do |path|
        r = Fontisan.validate(path)
        [r.valid?, r.status,
         r.issues.map { |i| [i.severity, i.category, i.message, i.location] }]
      end
    end
    expect(ractors.map { |r| ractor_value(r) }).to eq(expected)
  end

  it "subsets and reports glyph ids and outline hashes in a Ractor" do
    font = File.join(FIXTURES_DIR, "fonts", "NotoSans", "NotoSans-Regular.ttf").freeze
    expected_subset = Fontisan::Reference.subset(font, text: "A")
    got_subset = ractor_value(Ractor.new(font) do |path|
      Fontisan::Reference.subset(path, text: "A")
    end)
    expect(got_subset).to eq(expected_subset)

    expected_gids = Fontisan::Reference.glyph_ids(font, text: "A")
    got_gids = ractor_value(Ractor.new(font) do |path|
      Fontisan::Reference.glyph_ids(path, text: "A")
    end)
    expect(got_gids).to eq(expected_gids)

    expected_hashes = Fontisan::Reference.canonical_json(
      Fontisan::Reference.outline_hashes(font),
    )
    got_hashes = ractor_value(Ractor.new(font) do |path|
      Fontisan::Reference.canonical_json(Fontisan::Reference.outline_hashes(path))
    end)
    expect(got_hashes).to eq(expected_hashes)
  end

  it "returns the same typed Reference value classes in a non-main Ractor" do
    Dir.mktmpdir("fontisan-typed-ractor") do |dir|
      expected = {
        read: Fontisan::Reference.read(ttf).map { |value| value.class.name },
        scan: Fontisan::Reference.scan([ttf]).map { |value| value.class.name },
        audit: Fontisan::Reference.audit(ttf, validate: true)
          .map { |value| value.class.name },
        audit_dir: Fontisan::Reference.audit_dir(File.dirname(ttf))
          .map { |value| value.class.name },
        outline_hashes: Fontisan::Reference.outline_hashes(ttf).class.name,
        convert: Fontisan::Reference.convert(
          ttf, to: :woff, output: File.join(dir, "main.woff")
        ).class.name,
      }

      got = ractor_value(Ractor.new(ttf, File.dirname(ttf), dir) do |path, directory, out|
        {
          read: Fontisan::Reference.read(path).map { |value| value.class.name },
          scan: Fontisan::Reference.scan([path]).map { |value| value.class.name },
          audit: Fontisan::Reference.audit(path, validate: true)
            .map { |value| value.class.name },
          audit_dir: Fontisan::Reference.audit_dir(directory)
            .map { |value| value.class.name },
          outline_hashes: Fontisan::Reference.outline_hashes(path).class.name,
          convert: Fontisan::Reference.convert(
            path, to: :woff, output: File.join(out, "worker.woff")
          ).class.name,
        }
      end)

      expect(got).to eq(expected)
    end
  end

  it "returns deeply frozen, Ractor-shareable typed values" do
    row = Fontisan::Reference.scan([ttf]).first
    face = Fontisan::Reference.read(ttf).first

    expect(row).to be_frozen
    expect(row.data).to be_frozen
    expect(row.data["names"]).to be_frozen
    expect(Ractor.shareable?(row)).to be(true)
    expect(Ractor.shareable?(face)).to be(true)
  end

  it "keeps RactorSupport local state per Ractor, shared by its threads" do
    got = ractor_value(Ractor.new do
      Fontisan::RactorSupport.local_set(:probe, :worker)
      [Fontisan::RactorSupport.local(:probe),
       Thread.new { Fontisan::RactorSupport.local(:probe) }.value]
    end)

    expect(got).to eq(%i[worker worker])
    expect(Fontisan::RactorSupport.local(:probe)).to be_nil
  end

  it "resolves table registrations in a non-main Ractor" do
    Fontisan::Tables::Head
    expect(Fontisan::Tables::Registry.for("head")).to eq(Fontisan::Tables::Head)

    got = ractor_value(Ractor.new do
      Fontisan::Tables::Hvar
      [Fontisan::Tables::Registry.for("head"),
       Fontisan::Tables::Registry.for("HVAR"),
       Fontisan::Tables::Registry.tag_for(Fontisan::Tables::Hvar)]
    end)

    expect(got).to eq([Fontisan::Tables::Head, Fontisan::Tables::Hvar, "HVAR"])
  end

  it "does not spawn TableAnalyzer threads in a non-main Ractor" do
    expected = Fontisan::Collection::TableAnalyzer.new(
      Array.new(3) { Fontisan::FontLoader.load(ttf, mode: :full) },
      parallel: false,
    ).analyze

    got = ractor_value(Ractor.new(ttf) do |path|
      fonts = Array.new(3) { Fontisan::FontLoader.load(path, mode: :full) }
      before = Thread.list.size
      report = Fontisan::Collection::TableAnalyzer.new(
        fonts, parallel: true, thread_count: 4
      ).analyze
      [report, Thread.list.size - before]
    end)

    expect(got[0]).to eq(expected)
    expect(got[1]).to eq(0)
  end

  it "publishes a mapping snapshot without freezing the live mapping" do
    # A deferred sequence import keeps the live mapping reachable from the
    # snapshot through the Sequence key of sequence_importable_mappings. A
    # deep_dup copy made shareable froze that live mapping, so the model's
    # later ensure_mappings_imported! raised FrozenError (the omml models).
    model = Class.new(Lutaml::Model::Serializable) do
      import_model_attributes :eg_fontisan_probe
      xml do
        root "probe"
        sequence do
          import_model_mappings :eg_fontisan_probe
        end
      end
    end

    expect(model.mappings[:xml]).not_to be_frozen
  end
end
