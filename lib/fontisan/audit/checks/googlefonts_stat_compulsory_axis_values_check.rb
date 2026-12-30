# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # A font's STAT table must contain the compulsory axis values from the
      # Google Fonts Axis Registry.
      #
      # Port of Fontspector's `googlefonts/STAT/compulsory_axis_values` check.
      class GooglefontsStatCompulsoryAxisValuesCheck < Check
        HEADER = [
          "Name", "Axis", "Current Value", "Expected Value",
          "Current Flags", "Expected Flags",
          "Current Linked Value", "Expected Linked Value"
        ].freeze

        def self.call(font)
          return [] unless font.has_table?("fvar")

          axes = ExpectedFont.font_axes(font)
          current = ExpectedFont.stat_axis_values_current(
            font, ExpectedFont::AXES_TO_CHECK
          )
          return [] if current.nil?

          name_result = ExpectedFont.build_name_table(font)
          expected = ExpectedFont.build_stat_expected(
            name_result.name_table, axes
          ).select { |(axis, _name), _value| ExpectedFont::AXES_TO_CHECK.include?(axis) }

          keys = (current.keys + expected.keys).sort.uniq
          rows = keys.map do |key|
            axis, name = key
            current_value = current[key]
            expected_value = expected[key]
            [
              name, axis,
              value_or_na(current_value), value_or_na(expected_value),
              current_value ? current_value.flags.to_s : "N/A",
              expected_value ? expected_value.flags.to_s : "N/A",
              linked_or_na(current_value), linked_or_na(expected_value)
            ]
          end
          missing_italic_av = rows.none? { |row| row[0].include?("Italic") }
          fvar = font.table("fvar")
          is_italic = fvar ? fvar.axes.any? { |axis| axis.axis_tag.to_s == "ital" } : false
          issues = []
          if is_italic && missing_italic_av
            issues << issue(
              severity: :error,
              message: "Italic Axis Value missing.",
              location: "STAT.axisValues",
            )
          end
          if current != expected
            table = FontspectorUtil.markdown_table(HEADER, rows)
            issues << issue(
              severity: :error,
              message: "Compulsory STAT Axis Values are incorrect:\n\n" \
                       "#{table}\n\n",
              location: "STAT.axisValues",
            )
          end
          issues
        end

        def self.value_or_na(entry)
          entry ? FontspectorUtil.f32_to_s(entry.value) : "N/A"
        end
        private_class_method :value_or_na

        def self.linked_or_na(entry)
          return "N/A" if entry.nil? || entry.linked_value.nil?

          FontspectorUtil.f32_to_s(entry.linked_value)
        end
        private_class_method :linked_or_na

        def self.code
          :"googlefonts/STAT/compulsory_axis_values"
        end
      end
    end
  end
end
