# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Flags editor/source tables that should not ship in a release font.
      #
      # Port of Fontspector's `unwanted_tables` check (the 16-table list
      # is unchanged from FontBakery's legacy check).
      class UnwantedTablesCheck < Check
        UNWANTED_TABLES = {
          "FFTM" => "redundant FontForge timestamp info",
          "TTFA" => "redundant TTFAutohint table",
          "TSI0" => "data only used in VTT",
          "TSI1" => "data only used in VTT",
          "TSI2" => "data only used in VTT",
          "TSI3" => "data only used in VTT",
          "TSI5" => "data only used in VTT",
          "TSIC" => "data only used in VTT",
          "TSIV" => "data only used in VOLT",
          "TSIP" => "data only used in VOLT",
          "TSIS" => "data only used in VOLT",
          "TSID" => "data only used in VOLT",
          "TSIJ" => "data only used in VOLT",
          "TSIB" => "data only used in VOLT",
          "prop" => "AAT table; new fonts should not use it",
          "Debg" => "FontTools debugging table",
        }.freeze

        def self.call(font)
          UNWANTED_TABLES.filter_map do |tag, reason|
            next unless font.has_table?(tag)

            issue(severity: :error,
                  message: "Unwanted table '#{tag}': #{reason}",
                  location: "tables.#{tag}")
          end
        end

        def self.code
          :unwanted_tables
        end
      end
    end
  end
end
