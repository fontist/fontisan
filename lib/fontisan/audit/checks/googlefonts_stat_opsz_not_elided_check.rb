# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # STAT 'opsz' axis values must not be marked as elidable.
      #
      # Port of Fontspector's `googlefonts/STAT/opsz_not_elided` check.
      class GooglefontsStatOpszNotElidedCheck < Check
        ELIDABLE_AXIS_VALUE_NAME = 0x0002

        def self.call(font)
          return [] unless font.has_table?("STAT")

          data = font.table_data("STAT")
          axes = StatTable.axes(data)
          opsz_index = axes.index { |axis| axis.tag == "opsz" }
          return [] if opsz_index.nil?

          issues = []
          StatTable.axis_values(data).each do |value|
            is_opsz = if value.format == 4
                        value.axis_values.any? { |index, _raw| index == opsz_index }
                      else
                        value.axis_index == opsz_index
                      end
            next unless is_opsz
            next unless (value.flags & ELIDABLE_AXIS_VALUE_NAME) != 0

            value_str = if value.format == 4
                          "Format4"
                        else
                          StatTable.fixed_shortest(value.raw_values.first.to_i)
                        end
            message = "STAT table 'opsz' axis value '#{value_str}' is marked as " \
                      "elidable. Optical size values should not be elidable."
            issues << issue(severity: :warning, message: message,
                            location: "STAT.axisValues")
          end
          issues
        end

        def self.code
          :"googlefonts/STAT/opsz_not_elided"
        end
      end
    end
  end
end
