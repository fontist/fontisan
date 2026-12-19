# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Format 12 cmap subtables must map codepoints beyond the Basic
      # Multilingual Plane and cover every codepoint a format 4 subtable
      # maps.
      #
      # Port of Fontspector's `cmap/format_12` check.
      class CmapFormat12Check < Check
        NON_BMP_THRESHOLD = 0x0FFF

        def self.call(font)
          cmap = font.table("cmap")
          return [] unless cmap

          data = cmap.to_binary_s
          fmt4 = {}
          fmt12_tables = []
          cmap.read_encoding_records(data).each do |record|
            subtable = cmap.extract_subtable_data(record, data)
            next unless subtable && subtable.length >= 2

            case subtable[0, 2].unpack1("n")
            when 4
              cmap.parse_format_4(subtable, fmt4) if fmt4.empty?
            when 12
              map = {}
              cmap.parse_format_12(subtable, map)
              fmt12_tables << map
            end
          end
          return [] if fmt12_tables.empty?

          fmt12_tables.flat_map { |map| issues_for(map, fmt4) }
        end

        def self.issues_for(map, fmt4)
          issues = []
          unless map.keys.any? { |cp| cp > NON_BMP_THRESHOLD }
            issues << issue(severity: :error,
                            message: "A format 12 subtable did not contain any " \
                                     "codepoints beyond the Basic Multilingual " \
                                     "Plane (BMP)",
                            location: "cmap.format12")
          end
          unmapped = fmt4.keys.reject { |cp| map.key?(cp) }.sort
          unless unmapped.empty?
            listed = unmapped.first(20).map { |cp| format("U+%04X", cp) }.join(", ")
            if unmapped.size > 20
              listed += ", … (+#{unmapped.size - 20} more)"
            end
            issues << issue(severity: :warning,
                            message: "The format 12 subtable did not contain " \
                                     "all codepoints from the format 4 " \
                                     "subtable: #{listed}",
                            location: "cmap.format12")
          end
          issues
        end
        private_class_method :issues_for

        def self.code
          :"cmap/format_12"
        end
      end
    end
  end
end
