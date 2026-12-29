# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # STAT axis values other than 'ital' must not have "Italic" in their
      # name strings.
      #
      # Port of Fontspector's Google Fonts `STAT_strings` check.
      class StatStringsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("STAT")

          data = font.table_data("STAT")
          axes = StatTable.axes(data)
          ital_pos = axes.index { |axis| axis.tag == "ital" }
          name_ids = {}
          StatTable.axis_values(data).each do |value|
            if value.format == 4
              value.axis_values.each do |pair|
                name_ids[value.value_name_id] = true if pair[0] != ital_pos
              end
            elsif value.axis_index != ital_pos
              name_ids[value.value_name_id] = true
            end
          end
          name = font.has_table?("name") ? font.table("name") : nil
          problems = name_ids.keys.select do |name_id|
            FontFacts.name_strings(name, name_id).any? do |string|
              string.downcase.include?("italic")
            end
          end.map(&:to_s).sort
          return [] if problems.empty?

          [issue(
            severity: :error,
            message: "The following AxisValue entries on the STAT table should " \
                     "not contain \"Italic\": #{problems.join(', ')}",
            location: "STAT.axisValues",
          )]
        end

        def self.code
          :STAT_strings
        end
      end
    end
  end
end
