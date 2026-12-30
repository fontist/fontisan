# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Context do
  let(:ttf) { File.join(FIXTURES_DIR, "fonttools", "TestTTF.ttf") }

  around do |example|
    previous = Fontisan.context
    example.run
  ensure
    Fontisan.context_store.delete(:fontisan_active_context)
    previous
  end

  def ractor_value(ractor)
    Ractor.method_defined?(:value) ? ractor.value : ractor.take
  end

  it "owns independent logger, configuration, cache and engine state" do
    first = described_class.new
    second = described_class.new
    first.config[:engine_hint] = :ruby
    first.cache[:parsed] = true
    first.logger = Logger.new(File::NULL)

    expect(second.config).to eq({})
    expect(second.cache).to eq({})
    expect(second.logger).not_to equal(first.logger)
    expect(second.engine).not_to equal(first.engine)
  end

  it "exposes a per-caller default Context and accepts explicit contexts" do
    default = Fontisan.context
    expect(default).to be_a(described_class)
    expect(Fontisan.context).to equal(default)

    explicit = described_class.new
    expect(Fontisan.with_context(explicit) { Fontisan.context }).to equal(explicit)
    expect(Fontisan.context).to equal(default)
  end

  it "routes Reference engine counters to the explicit Context" do
    Fontisan::Engine.reset!
    context = described_class.new
    Fontisan::Reference.read(ttf, context: context)

    expect(context.engine.counters.transform_values(&:to_h))
      .to eq(ruby: { read: 1 })
    expect(Fontisan::Engine.counters).to eq({})
  end

  it "runs top-level public API in a Ractor with no setup or publish step" do
    expected_info = Fontisan.info(ttf)
    expected_validation = Fontisan.validate(ttf)

    got = ractor_value(Ractor.new(ttf, described_class) do |path, context_class|
      info = Fontisan.info(path)
      report = Fontisan.validate(path)
      context = context_class.new
      face = Fontisan::Reference.read(path, context: context)
      [
        info.family_name,
        info.font_format,
        report.valid?,
        report.status,
        face.map { |value| value.class.name },
        context.engine.counters.transform_values(&:to_h),
      ]
    end)

    expect(got[0, 4]).to eq([
                              expected_info.family_name,
                              expected_info.font_format,
                              expected_validation.valid?,
                              expected_validation.status,
                            ])
    expect(got[4]).to eq(["Fontisan::Reference::ReadFace"])
    expect(got[5]).to eq(ruby: { read: 1 })
  end

  it "does not leak main-Ractor Context state into a worker Ractor" do
    Fontisan.context.config[:worker_leak] = true
    Fontisan.context.cache[:worker_leak] = true

    got = ractor_value(Ractor.new do
      context = Fontisan.context
      [context.config[:worker_leak], context.cache[:worker_leak],
       context.equal?(Fontisan.default_context)]
    end)

    expect(got).to eq([nil, nil, true])
  ensure
    Fontisan.context.config.delete(:worker_leak)
    Fontisan.context.cache.delete(:worker_leak)
  end

  it "resets only its own Context state" do
    context = described_class.new
    context.cache[:entry] = :value
    Fontisan::Reference.read(ttf, context: context)
    expect(context.engine.counters).not_to be_empty

    context.reset!

    expect(context.cache).to eq({})
    expect(context.engine.counters).to eq({})
  end

  it "delegates the module logger to the active Context" do
    context = described_class.new
    log = Logger.new(File::NULL)

    Fontisan.with_context(context) { Fontisan.logger = log }

    expect(context.logger).to equal(log)
    expect(Fontisan.context.logger).not_to equal(log)
  end
end
