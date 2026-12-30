# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Validation::Profile do
  describe "the profiles on disk" do
    it "loads every profile YAML with a name and requirements" do
      names = Fontisan::Validation::Runner.profile_names
      expect(names).to include(
        "basic", "font_book", "opentype", "web_font", "audit_default",
        "fontspector", "structural", "ots", "layout", "variable", "hinting",
        "spec", "per_table", "indexability", "usability", "production",
        "spec_compliance", "web", "default", "strict"
      )
      names.each do |name|
        profile = Fontisan::Validation::Runner.profile(name)
        expect(profile.name).to eq(name)
        expect(profile.requirements).not_to be_empty
        ids = profile.requirements.map(&:id)
        expect(ids.uniq).to eq(ids), "#{name} repeats a requirement id"
      end
    end

    it "composes imports depth-first with unique requirement ids" do
      default = Fontisan::Validation::Runner.profile(:default)
      basic = Fontisan::Validation::Runner.profile(:basic)
      audit = Fontisan::Validation::Runner.profile(:audit_default)

      ids = default.requirements.map(&:id)
      expect(ids.first(basic.requirements.size)).to eq(basic.requirements.map(&:id))
      expect(ids.size).to eq(basic.requirements.size + audit.requirements.size)
      expect(ids).to include("required_tables", "table_directory", "ot_layout")

      web = Fontisan::Validation::Runner.profile(:web)
      expect(web.requirements.map(&:id)).to include("character_coverage",
                                                    "ots_compatibility")
    end

    it "keeps the Fontspector profile at the 229 universal checks" do
      profile = Fontisan::Validation::Runner.profile(:fontspector)
      expect(profile.requirements.size).to eq(229)
      expect(profile.requirements).to all(
        be_a(Fontisan::Validation::Requirements::CheckRequirement),
      )
    end

    it "names a requirement class for every requirement type tag" do
      map = Fontisan::Validation::Profile::REQUIREMENT_CLASS_MAP
      expect(map.keys.sort).to eq(
        %w[
          check cmap_bmp_coverage cmap_format4 cmap_glyph_indices
          cmap_unicode_mapping field_all_nonzero field_any_nonzero
          field_nonempty field_one_of field_range field_relation
          glyf_accessible glyf_no_clipping glyf_valid_contours
          name_record name_value tables_required
        ],
      )
      map.each_value do |class_name|
        expect(Object.const_get(class_name) < Fontisan::Validation::Requirement)
          .to be true
      end
      seen = Fontisan::Validation::Runner.profile_names.flat_map do |name|
        Fontisan::Validation::Runner.profile(name).requirements.map(&:class)
      end
      expect(seen).to all(be_a(Class))
    end

    it "names known model fields and registered check codes" do
      Fontisan::Validation::Runner.profile_names.each do |name|
        Fontisan::Validation::Runner.profile(name).requirements.each do |req|
          case req
          when Fontisan::Validation::Requirements::CheckRequirement
            expect(Fontisan::Audit::CheckRegistry.check_for(req.check))
              .not_to be_nil, "#{name}: #{req.id} names unknown check #{req.check}"
          when Fontisan::Validation::Requirements::FieldOneOfRequirement,
               Fontisan::Validation::Requirements::FieldRangeRequirement,
               Fontisan::Validation::Requirements::FieldNonemptyRequirement
            expect(Fontisan::Validation::Model::KNOWN_FIELDS[req.table])
              .to include(req.field), "#{name}: #{req.id} names unknown field"
          when Fontisan::Validation::Requirements::FieldAnyNonzeroRequirement,
               Fontisan::Validation::Requirements::FieldAllNonzeroRequirement
            req.fields.each do |field|
              expect(Fontisan::Validation::Model::KNOWN_FIELDS[req.table])
                .to include(field), "#{name}: #{req.id} names unknown field"
            end
          when Fontisan::Validation::Requirements::FieldRelationRequirement
            [req.left, req.right].each do |path|
              table, field = path.split(".", 2)
              expect(Fontisan::Validation::Model::KNOWN_FIELDS[table])
                .to include(field), "#{name}: #{req.id} names unknown field #{path}"
            end
          end
        end
      end
    end

    it "is byte-identical to the canonical fontisan-rs profile YAML" do
      canonical = File.expand_path(
        "../../../../fontisan-rs/crates/fontisan/src/validation/profiles", __dir__
      )
      skip "fontisan-rs checkout not present" unless Dir.exist?(canonical)

      ruby_dir = described_class::PROFILES_DIR
      files = Dir.children(ruby_dir).sort
      expect(files).to eq(Dir.children(canonical).sort)
      files.each do |file|
        expect(File.binread(File.join(ruby_dir, file)))
          .to eq(File.binread(File.join(canonical, file))), "profile #{file} drifted"
      end
    end
  end

  describe "unknown profiles" do
    it "raises ArgumentError" do
      expect { Fontisan::Validation::Runner.profile(:nope) }
        .to raise_error(ArgumentError, "Unknown profile: nope")
      expect(Fontisan::Validation::Runner.profile?(:nope)).to be false
      expect(Fontisan::Validation::Runner.profile?("basic")).to be true
    end
  end
end
