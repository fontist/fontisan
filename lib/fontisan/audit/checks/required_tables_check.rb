# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Required tables against the sfnt flavour (TrueType → glyf/loca,
      # CFF → CFF /CFF2, variable → STAT), optional-table inventory and the
      # vmtx-without-VVAR warning.
      #
      # Port of Fontspector's `required_tables` check.
      class RequiredTablesCheck < Check
        OPTIONAL_TABLE_TAGS = [
          "cvt ", "fpgm", "prep", "VORG", "EBDT", "EBLC", "EBSC", "BASE",
          "GPOS", "GSUB", "JSTF", "gasp", "hdmx", "LTSH", "PCLT", "VDMX",
          "vhea", "vmtx", "kern"
        ].freeze
        REQUIRED_TABLES = %w[cmap head hhea hmtx maxp name OS/2 post].freeze

        def self.call(font)
          issues = []
          optional = OPTIONAL_TABLE_TAGS.select { |tag| font.has_table?(tag) }
          unless optional.empty?
            issues << issue(severity: :info,
                            message: "This font contains the following optional " \
                                     "tables:\n\n    #{optional.join("\n    ")}",
                            location: "tables")
          end

          missing = required_tables(font).reject { |tag| font.has_table?(tag) }
          version = font.header.sfnt_version
          if version == 0x4F54544F && !font.has_table?("CFF ") &&
              !font.has_table?("CFF2")
            missing << (font.has_table?("fvar") ? "CFF2" : "CFF ")
          elsif version == 0x00010000
            missing << "glyf" unless font.has_table?("glyf")
            missing << "loca" unless font.has_table?("loca")
          end
          unless missing.empty?
            issues << issue(severity: :error,
                            message: "This font is missing the following " \
                                     "required tables:\n\n    " \
                                     "#{missing.join("\n    ")}",
                            location: "tables")
          end

          if font.has_table?("fvar") && font.has_table?("vmtx") &&
              !font.has_table?("VVAR")
            issues << issue(severity: :warning,
                            message: "Font has a vmtx table but no VVAR table. " \
                                     "Adding a VVAR table speeds up processing " \
                                     "of vertical typesetting significantly with " \
                                     "only a minor file size increase.",
                            location: "tables.VVAR")
          end
          issues
        end

        def self.required_tables(font)
          required = REQUIRED_TABLES.dup
          required << "STAT" if font.has_table?("fvar")
          required
        end
        private_class_method :required_tables

        def self.code
          :required_tables
        end
      end
    end
  end
end
