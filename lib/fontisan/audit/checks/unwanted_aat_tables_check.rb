# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Flags Apple AAT tables (not in the Microsoft OpenType spec) that
      # should not appear in an OpenType release font.
      #
      # Port of Fontspector's `unwanted_aat_tables` check.
      #
      # @see https://developer.apple.com/fonts/TrueType-Reference-Manual/RM06/Chap6.html
      class UnwantedAatTablesCheck < Check
        UNWANTED_AAT_TABLES = %w[
          acnt ankr bdat bhed bloc bmap bsln EBSC fdsc feat fond gcid just
          kerx lcar ltag mort morx opbd prop trak xref Zaph
        ].freeze

        def self.call(font)
          UNWANTED_AAT_TABLES.filter_map do |tag|
            next unless font.has_table?(tag)

            issue(severity: :error,
                  message: "Unwanted AAT table '#{tag}' was found in the font " \
                           "and should be removed",
                  location: "tables.#{tag}")
          end
        end

        def self.code
          :unwanted_aat_tables
        end
      end
    end
  end
end
