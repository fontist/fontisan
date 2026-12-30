# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # STAT AxisValue names on axes other than ital/slnt must not contain
      # the word "Italic".
      #
      # Port of Fontspector's `adobefonts/STAT_strings` check.
      class AdobefontsStatStringsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("STAT")

          data = font.table_data("STAT")
          return [] unless data

          axes = StatTable.axes(data).map(&:tag)
          ital_pos = axes.index("ital")
          slnt_pos = axes.index("slnt")
          name_ids = {}
          StatTable.axis_values(data).each do |value|
            if value.format == 4
              value.axis_values.map(&:first).each do |axis_index|
                next if axis_index == ital_pos || axis_index == slnt_pos

                name_ids[value.value_name_id] = true
              end
            elsif [1, 2, 3].include?(value.format)
              next if [ital_pos, slnt_pos].include?(value.axis_index)

              name_ids[value.value_name_id] = true
            end
          end
          problems = name_ids.keys.select do |name_id|
            FontStyle.name_strings(font, name_id).any? do |string|
              string.downcase.include?("italic")
            end
          end.map(&:to_s).sort
          return [] if problems.empty?

          [issue(
            severity: :error,
            message: "The following AxisValue entries on the STAT table " \
                     "should not contain \"Italic\": #{problems.join(', ')}",
            location: "STAT.axisValues",
          )]
        end

        def self.code
          :"adobefonts/STAT_strings"
        end
      end
    end
  end
end
