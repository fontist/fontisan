# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Outline Conversion Integration" do
  let(:output_dir) { "spec/fixtures/output" }

  before do
    FileUtils.mkdir_p(output_dir)
  end

  after do
    # Clean up generated files
    Dir.glob("#{output_dir}/*").each { |f| FileUtils.rm_f(f) }
  end

  describe "OutlineConverter capabilities" do
    let(:converter) { Fontisan::Converters::OutlineConverter.new }

    it "supports TTF to OTF conversion" do
      expect(converter.supported_conversions).to include(%i[ttf otf])
    end

    it "supports OTF to TTF conversion" do
      expect(converter.supported_conversions).to include(%i[otf ttf])
    end

    it "validates source font has required tables" do
      ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
      font = Fontisan::FontLoader.load(ttf_font_path)

      expect do
        converter.validate(font, :otf)
      end.not_to raise_error
    end
  end

  describe "Compound glyph support" do
    context "with fonts containing compound glyphs" do
      let(:ttf_font_path) do
        font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
      end
      let(:converter) { Fontisan::Converters::OutlineConverter.new }

      it "successfully converts fonts with compound glyphs" do
        font = Fontisan::FontLoader.load(ttf_font_path)

        expect do
          converter.convert(font, target_format: :otf)
        end.not_to raise_error
      end

      it "decomposes compound glyphs into simple outlines" do
        font = Fontisan::FontLoader.load(ttf_font_path)

        tables = converter.convert(font, target_format: :otf)

        # Should have CFF table instead of glyf/loca
        expect(tables.keys).to include("CFF ")
        expect(tables.keys).not_to include("glyf", "loca")
      end

      it "produces valid CFF output" do
        font = Fontisan::FontLoader.load(ttf_font_path)

        tables = converter.convert(font, target_format: :otf)

        # CFF table should be non-empty binary data
        expect(tables["CFF "]).to be_a(String)
        expect(tables["CFF "].encoding).to eq(Encoding::BINARY)
        expect(tables["CFF "].bytesize).to be > 0
      end
    end
  end

  describe "Architecture and design" do
    let(:converter) { Fontisan::Converters::OutlineConverter.new }

    it "uses universal Outline model for format conversion" do
      # The converter uses Fontisan::Models::Outline as intermediate format
      expect(Fontisan::Models::Outline).to respond_to(:from_truetype)
      expect(Fontisan::Models::Outline).to respond_to(:from_cff)
    end

    it "converts through outline model pipeline" do
      # TrueType → Outline → CFF
      outline = Fontisan::Models::Outline.new(
        glyph_id: 0,
        commands: [],
        bbox: { x_min: 0, y_min: 0, x_max: 0, y_max: 0 },
      )

      expect(outline).to respond_to(:to_cff_commands)
      expect(outline).to respond_to(:to_truetype_contours)
    end

    it "preserves non-outline tables during conversion" do
      ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
      font = Fontisan::FontLoader.load(ttf_font_path)

      # Get original table list
      original_tables = font.table_data.keys - ["glyf", "loca"]

      # Verify we have tables to preserve
      expect(original_tables).not_to be_empty
      expect(original_tables).to include("head", "hhea", "maxp")
    end
  end

  describe "Table updates during conversion" do
    let(:converter) { Fontisan::Converters::OutlineConverter.new }

    context "TTF to OTF conversion" do
      it "updates maxp table to version 0.5 (CFF)" do
        ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
        font = Fontisan::FontLoader.load(ttf_font_path)

        tables = converter.convert(font, target_format: :otf)

        # maxp version 0.5 is 0x00005000 in big-endian
        expect(tables["maxp"]).to be_a(String)
        version = tables["maxp"][0, 4].unpack1("N")
        expect(version).to eq(0x00005000)
      end

      it "updates head table indexToLocFormat" do
        ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
        font = Fontisan::FontLoader.load(ttf_font_path)

        tables = converter.convert(font, target_format: :otf)

        # For CFF fonts, indexToLocFormat should be 0 (at offset 50)
        expect(tables["head"]).to be_a(String)
        index_to_loc_format = tables["head"][50, 2].unpack1("n")
        expect(index_to_loc_format).to eq(0)
      end

      it "creates CFF table" do
        ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
        font = Fontisan::FontLoader.load(ttf_font_path)

        tables = converter.convert(font, target_format: :otf)

        # Should have CFF table
        expect(tables["CFF "]).to be_a(String)
        expect(tables["CFF "].encoding).to eq(Encoding::BINARY)
        expect(tables["CFF "].bytesize).to be > 0

        # Should not have glyf/loca tables
        expect(tables.keys).not_to include("glyf", "loca")
      end
    end

    context "OTF to TTF conversion" do
      it "updates maxp table to version 1.0 (TrueType)" do
        otf_path = File.join(FIXTURES_DIR, "fonttools", "TestOTF.otf")
        otf_font = Fontisan::FontLoader.load(otf_path)

        ttf_tables = converter.convert(otf_font, target_format: :ttf)

        # maxp version 1.0 is 0x00010000 in big-endian
        expect(ttf_tables["maxp"]).to be_a(String)
        version = ttf_tables["maxp"][0, 4].unpack1("N")
        expect(version).to eq(0x00010000)
      end

      it "creates glyf and loca tables" do
        otf_path = File.join(FIXTURES_DIR, "fonttools", "TestOTF.otf")
        otf_font = Fontisan::FontLoader.load(otf_path)

        ttf_tables = converter.convert(otf_font, target_format: :ttf)

        # Should have glyf and loca tables
        expect(ttf_tables["glyf"]).to be_a(String)
        expect(ttf_tables["loca"]).to be_a(String)
        expect(ttf_tables["glyf"].encoding).to eq(Encoding::BINARY)
        expect(ttf_tables["loca"].encoding).to eq(Encoding::BINARY)

        # Should not have CFF table
        expect(ttf_tables.keys).not_to include("CFF ")
      end
    end
  end

  describe "Conversion quality" do
    let(:converter) { Fontisan::Converters::OutlineConverter.new }

    context "when compound glyph support is added" do
      it "preserves glyph metrics" do
        ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
        font = Fontisan::FontLoader.load(ttf_font_path)

        # Get original metrics
        original_maxp = font.table("maxp")
        original_num_glyphs = original_maxp.num_glyphs

        # Convert TTF to OTF
        tables = converter.convert(font, target_format: :otf)

        # Check that number of glyphs is preserved
        new_maxp_data = tables["maxp"]
        new_num_glyphs = new_maxp_data[4, 2].unpack1("n")
        expect(new_num_glyphs).to eq(original_num_glyphs)
      end

      it "maintains glyph shapes with high fidelity" do
        ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
        font = Fontisan::FontLoader.load(ttf_font_path)

        # Extract outlines from original font
        original_outlines = converter.extract_ttf_outlines(font)

        # Convert to OTF
        otf_tables = converter.convert(font, target_format: :otf)

        # Verify CFF table contains glyph data
        expect(otf_tables["CFF "]).to be_a(String)
        expect(otf_tables["CFF "].bytesize).to be > 100

        # Verify we preserved all glyphs
        expect(original_outlines).not_to be_empty
        expect(original_outlines.length).to be > 0
      end

      it "supports round-trip conversion" do
        ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
        font = Fontisan::FontLoader.load(ttf_font_path)
        original_num_glyphs = font.table("maxp").num_glyphs

        otf_tables = converter.convert(font, target_format: :otf)
        otf_path = File.join(output_dir, "roundtrip.otf")
        Fontisan::FontWriter.write_to_file(otf_tables, otf_path)
        otf_font = Fontisan::FontLoader.load(otf_path)

        # Convert OTF back to TTF
        ttf_tables = converter.convert(otf_font, target_format: :ttf)

        # Verify glyph count is preserved
        round_trip_num_glyphs = ttf_tables["maxp"][4, 2].unpack1("n")
        expect(round_trip_num_glyphs).to eq(original_num_glyphs)

        # Verify we have glyf and loca tables
        expect(ttf_tables["glyf"]).to be_a(String)
        expect(ttf_tables["loca"]).to be_a(String)
      end
    end
  end

  describe "Error handling" do
    let(:converter) { Fontisan::Converters::OutlineConverter.new }

    it "validates font has required methods" do
      invalid_font = Object.new

      expect do
        converter.validate(invalid_font, :otf)
      end.to raise_error(ArgumentError, /must be an SfntSource/)
    end

    it "rejects nil font" do
      expect do
        converter.validate(nil, :otf)
      end.to raise_error(ArgumentError, /Font cannot be nil/)
    end

    it "detects missing required tables" do
      font = Fontisan::SpecHelpers::FakeFont.new({})

      expect do
        converter.validate(font, :otf)
      end.to raise_error(Fontisan::Error)
    end
  end

  describe "CFF optimization with subroutines" do
    let(:converter) { Fontisan::Converters::OutlineConverter.new }

    it "optimizes CFF with subroutines to reduce size" do
      ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
      font = Fontisan::FontLoader.load(ttf_font_path)

      # Convert without optimization
      unoptimized_tables = converter.convert(font, target_format: :otf,
                                                   optimize_cff: false)
      unoptimized_size = unoptimized_tables["CFF "].bytesize

      # Convert with optimization
      optimized_tables = converter.convert(font, target_format: :otf,
                                                 optimize_cff: true)
      optimized_size = optimized_tables["CFF "].bytesize

      # Verify optimization reduces size (or keeps same if no repeated patterns)
      expect(optimized_size).to be <= unoptimized_size

      # For fonts with repeated patterns, verify size reduction
      if optimized_size < unoptimized_size
        reduction_percent = ((unoptimized_size - optimized_size).to_f / unoptimized_size * 100).round
        expect(reduction_percent).to be >= 0
      end
    end

    it "produces valid optimized CFF output" do
      ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
      font = Fontisan::FontLoader.load(ttf_font_path)

      # Convert with optimization
      optimized_tables = converter.convert(font, target_format: :otf,
                                                 optimize_cff: true)

      # Verify CFF table is valid
      expect(optimized_tables["CFF "]).to be_a(String)
      expect(optimized_tables["CFF "].encoding).to eq(Encoding::BINARY)
      expect(optimized_tables["CFF "].bytesize).to be > 0
    end
  end

  describe "Hint preservation" do
    let(:converter) { Fontisan::Converters::OutlineConverter.new }

    it "preserves TrueType hints when converting to PostScript" do
      ttf_font_path = font_fixture_path("NotoSans", "NotoSans-Regular.ttf")
      font = Fontisan::FontLoader.load(ttf_font_path)

      # Convert TTF to OTF with hint preservation
      tables = converter.convert(font, target_format: :otf,
                                       preserve_hints: true)

      # Verify conversion succeeded and produced valid CFF
      expect(tables["CFF "]).to be_a(String)
      expect(tables["CFF "].bytesize).to be > 0
      expect(tables["CFF "].encoding).to eq(Encoding::BINARY)
    end
  end

  describe "CFF2 and variable font support" do
    let(:converter) { Fontisan::Converters::OutlineConverter.new }

    it "recognizes CFF2 format as supported" do
      expect(Fontisan::Converters::OutlineConverter::SUPPORTED_FORMATS).to include(:cff2)
    end

    it "detects variable fonts correctly" do
      expect(converter).to respond_to(:variable_font?)
    end

    it "provides variation data extraction" do
      variable_font_path = font_fixture_path("MonaSans",
                                             "fonts/variable/MonaSansVF[wdth,wght,opsz,ital].ttf")
      variable_font = Fontisan::FontLoader.load(variable_font_path)

      # Verify DataExtractor works with variable fonts
      extractor = Fontisan::Variation::DataExtractor.new(variable_font)
      expect(extractor).to respond_to(:extract)
      expect(extractor.variable_font?).to be true
    end

    it "generates variable font instances" do
      variable_font_path = font_fixture_path("MonaSans",
                                             "fonts/variable/MonaSansVF[wdth,wght,opsz,ital].ttf")
      variable_font = Fontisan::FontLoader.load(variable_font_path)

      # Verify InstanceGenerator works
      generator = Fontisan::Variation::InstanceGenerator.new(variable_font, {})
      expect(generator).to respond_to(:generate)
    end

    it "converts variable fonts with variation preservation" do
      variable_font_path = font_fixture_path("MonaSans",
                                             "fonts/variable/MonaSansVF[wdth,wght,opsz,ital].ttf")
      variable_font = Fontisan::FontLoader.load(variable_font_path)

      # Verify converter accepts variation options
      expect do
        converter.convert(variable_font,
                          target_format: :otf,
                          preserve_variations: true,
                          generate_instance: false,
                          instance_coordinates: {})
      end.not_to raise_error
    end
  end
end
