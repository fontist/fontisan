# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Audit::Checks::HintingBytecodeCheck do
  let(:tmpdir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(tmpdir) if File.exist?(tmpdir) }

  def compile_small_ttf(instructions)
    ufo = Fontisan::Ufo::Font.new
    ufo.info.units_per_em = 1000
    ufo.info.family_name = "CheckTest"
    ufo.info.postscript_font_name = "CheckTest-Regular"

    glyph = Fontisan::Ufo::Glyph.new(name: "A")
    glyph.width = 500
    glyph.add_unicode(0x41)
    glyph.add_contour(Fontisan::Ufo::Contour.new([
                                                   Fontisan::Ufo::Point.new(x: 0, y: 0, type: "line"),
                                                   Fontisan::Ufo::Point.new(x: 0, y: 700, type: "line"),
                                                   Fontisan::Ufo::Point.new(x: 500, y: 700, type: "line"),
                                                   Fontisan::Ufo::Point.new(x: 500, y: 0, type: "line"),
                                                 ]))
    glyph.tt_instructions = instructions
    ufo.layers.default_layer.add(glyph)
    path = File.join(tmpdir, "check-#{SecureRandom.hex(4)}.ttf")
    Fontisan::Ufo::Compile::TtfCompiler.new(ufo).compile(output_path: path)
    Fontisan::FontLoader.load(path)
  end

  it "registers the check and validation profile" do
    expect(Fontisan::Audit::CheckRegistry.check_for(:hinting_bytecode))
      .to eq(described_class)
    expect(described_class.code).to eq(:hinting_bytecode)
    expect(Fontisan::Validation::Runner.profile_names).to include("hint_bytecode")
    profile = Fontisan::Validation::Runner.profile(:hint_bytecode)
    expect(profile.requirements.map(&:id)).to eq(["hinting_bytecode"])
  end

  it "keeps the validation profile content exact" do
    path = File.join(Fontisan::Validation::Profile::PROFILES_DIR,
                     "hint_bytecode.yml")
    expect(File.read(path)).to eq(<<~YAML)
      name: hint_bytecode
      description: Bounded TrueType bytecode and CFF hint validation
      loading_mode: full
      severity_threshold: warning
      requirements:
        - id: hinting_bytecode
          type: check
          check: hinting_bytecode
    YAML
  end

  it "reports structured stack-underflow issues from glyph instructions" do
    font = compile_small_ttf([0x21].pack("C*")) # POP with empty stack
    issues = described_class.call(font)
    expect(issues).to all(be_a(Fontisan::Models::ValidationReport::Issue))
    expect(issues.map(&:category).uniq).to eq(["hinting_bytecode"])
    expect(issues.map(&:message)).to include(
      a_string_matching(/stack underflow at POP/),
    )
  end

  it "passes a balanced glyph program without errors" do
    font = compile_small_ttf([0xB0, 0x01, 0x21].pack("C*"))
    issues = described_class.call(font)
    expect(issues.reject { |i| i.severity == "warning" }).to be_empty
  end
end
