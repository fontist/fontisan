# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # VTT and VOLT source data must not ship in a font: VOLT leaves `zz*`
      # feature tags and language-system tags behind (the `TSI*`/`TSIV`
      # tables are covered by unwanted_tables).
      #
      # Port of Fontspector's `vtt_volt_data` check.
      class VttVoltDataCheck < Check
        VOLT_PREFIX = "zz"

        def self.call(font)
          issues = []
          issues.concat(feature_issues(font))
          issues.concat(langsys_issues(font))
          issues
        end

        def self.feature_issues(font)
          bad = layout_values(font) { |t| Tables::LayoutCommon.feature_tags(t) }
            .select { |tag| tag.start_with?(VOLT_PREFIX) }.uniq
          return [] if bad.empty?

          [issue(severity: :error,
                 message: "Found unwanted VOLT feature tags:\n\n#{bullet_list(bad)},",
                 location: "GSUB.features")]
        end
        private_class_method :feature_issues

        def self.langsys_issues(font)
          bad = layout_values(font) { |t| Tables::LayoutCommon.lang_sys_tags(t) }
            .select { |tag| tag.start_with?(VOLT_PREFIX) }.uniq
          return [] if bad.empty?

          [issue(severity: :error,
                 message: "Found unwanted VOLT language system tags:\n\n" \
                          "#{bullet_list(bad)}",
                 location: "GSUB.scripts")]
        end
        private_class_method :langsys_issues

        def self.layout_values(font)
          %w[GSUB GPOS].flat_map do |tag|
            table = font.has_table?(tag) ? font.table(tag) : nil
            table ? yield(table) : []
          end
        end
        private_class_method :layout_values

        def self.bullet_list(items)
          items.map { |item| "* #{item}" }.join("\n")
        end
        private_class_method :bullet_list

        def self.code
          :vtt_volt_data
        end
      end
    end
  end
end
