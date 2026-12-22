# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Validation::Runner do
  let(:font_path) { fixture_path("fonttools/TestTTF.ttf") }
  let(:font) { Fontisan::FontLoader.load(font_path, mode: :full) }

  describe ".validate" do
    it "runs the default profile's requirements in order" do
      result = described_class.validate(font, profile: :default)
      ids = result.check_results.map(&:check_id)
      expect(ids).to eq(described_class.requirements_for(:default).map(&:id))
      expect(ids).to include("required_tables", "units_per_em", "table_directory")
    end

    it "reports every issue's category as a requirement id of the profile" do
      result = described_class.validate(font, profile: :default)
      expect(result.issues.map(&:category).uniq - result.check_results.map(&:check_id))
        .to eq([])
    end

    it "accepts a clean font under the basic profile" do
      expect(described_class.issues_for(font, profile: :basic)).to eq([])
    end

    it "wraps a failing requirement into a fatal issue" do
      bad = Fontisan::Validation::Requirements::CheckRequirement.new(
        id: "bad_check", check: "no_such_check",
      )
      result = described_class.validate_requirements(font, [bad])

      expect(result.issues.size).to eq(1)
      issue = result.issues.first
      expect(issue.severity).to eq("fatal")
      expect(issue.category).to eq("bad_check")
      expect(issue.message).to eq(
        "Check bad_check failed to execute: ArgumentError: unknown check `no_such_check`",
      )
      expect(result.check_results.first.passed).to be false
    end

    it "raises ArgumentError for an unknown profile" do
      expect { described_class.validate(font, profile: :nope) }
        .to raise_error(ArgumentError, "Unknown profile: nope")
    end
  end

  describe "requirement evaluators" do
    it "checks a field range against the typed model" do
      ok = Fontisan::Validation::Requirements::FieldRangeRequirement.new(
        id: "units_per_em", table: "head", field: "units_per_em",
        min: 16, max: 16_384
      )
      expect(ok.evaluate(font)).to eq([])

      bad = Fontisan::Validation::Requirements::FieldRangeRequirement.new(
        id: "units_per_em", table: "head", field: "units_per_em", max: 10,
      )
      issues = bad.evaluate(font)
      expect(issues.size).to eq(1)
      expect(issues.first.category).to eq("units_per_em")
      expect(issues.first.severity).to eq("error")
      expect(issues.first.message).to match(/\Ahead\.units_per_em is \d+ but must be <= 10\z/)
      expect(issues.first.location).to eq("head.units_per_em")
    end

    it "skips a field absent for the table version" do
      # TestOTF is CFF: its maxp is version 0.5, so max_zones does not exist.
      cff = Fontisan::FontLoader.load(fixture_path("fonttools/TestOTF.otf"),
                                      mode: :full)
      req = Fontisan::Validation::Requirements::FieldRangeRequirement.new(
        id: "maxp_zones", table: "maxp", field: "max_zones", min: 1, max: 2,
      )
      expect(req.evaluate(cff)).to eq([])
    end

    it "reports a missing required table once" do
      req = Fontisan::Validation::Requirements::TablesRequiredRequirement.new(
        id: "required_tables", tables: %w[head nope],
      )
      issues = req.evaluate(font)
      expect(issues.map(&:message)).to eq(["Required table 'nope' is missing"])
      expect(issues.first.location).to eq("nope")
    end

    it "checks name records and name values" do
      rec = Fontisan::Validation::Requirements::NameRecordRequirement.new(
        id: "win", platform_id: 3, encoding_id: 1, language_id: 1033,
      )
      expect(rec.evaluate(font)).to eq([])

      missing = Fontisan::Validation::Requirements::NameRecordRequirement.new(
        id: "nope", platform_id: 9, encoding_id: 9, language_id: 9,
      )
      expect(missing.evaluate(font).first.message)
        .to eq("name table has no record with platform 9, encoding 9, language 9")

      ps = Fontisan::Validation::Requirements::NameValueRequirement.new(
        id: "postscript_name", name_id: 6, pattern: "^[A-Za-z0-9-]+$",
      )
      expect(ps.evaluate(font)).to eq([])
    end

    it "checks field relations" do
      rel = Fontisan::Validation::Requirements::FieldRelationRequirement.new(
        id: "head_x_range", left: "head.x_min", op: "<", right: "head.x_max",
      )
      expect(rel.evaluate(font)).to eq([])
    end

    it "checks a check requirement through the check registry" do
      req = Fontisan::Validation::Requirements::CheckRequirement.new(
        id: "ot_head", check: "ot_head",
      )
      klass = Fontisan::Audit::CheckRegistry.check_for(:ot_head)
      expect(req.evaluate(font)).to eq(klass.call(font))
    end

    it "runs the semantic cmap requirements against the cmap model" do
      req = Fontisan::Validation::Requirements::CmapUnicodeMappingRequirement.new(
        id: "cmap_unicode_mapping",
      )
      expect(req.evaluate(font)).to eq([])

      fmt4 = Fontisan::Validation::Requirements::CmapFormat4Requirement.new(
        id: "cmap_format4",
      )
      expect(fmt4.evaluate(font)).to eq([])

      ind = Fontisan::Validation::Requirements::CmapGlyphIndicesRequirement.new(
        id: "cmap_glyph_indices",
      )
      expect(ind.evaluate(font)).to eq([])
    end
  end

  describe "Fontisan.validate" do
    it "uses the unified default profile" do
      report = Fontisan.validate(font_path)
      expect(report).to be_a(Fontisan::Models::ValidationReport)
      expect(report.profile).to eq("default")
      expect(report.checks_performed).to include("required_tables", "table_directory")
      expect(report.checks_performed.size).to eq(31)
    end

    it "raises ArgumentError for an unknown profile" do
      expect { Fontisan.validate(font_path, profile: :nope) }
        .to raise_error(ArgumentError, "Unknown profile: nope")
    end
  end
end
