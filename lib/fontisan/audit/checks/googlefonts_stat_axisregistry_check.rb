# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # STAT axis value names and coordinates must match the Google Fonts
      # Axis Registry fallback names.
      #
      # Port of Fontspector's `googlefonts/STAT/axisregistry` check.
      class GooglefontsStatAxisregistryCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          data = font.has_table?("STAT") ? font.table_data("STAT") : nil
          return [missing_stat] if data.nil? || data.bytesize < 16

          axes = StatTable.axes(data).map(&:tag)
          count, values_offset = data.byteslice(12, 6).unpack("nN")
          if count.to_i.zero? || values_offset.to_i.zero?
            return [issue(
              severity: :error,
              message: "STAT table is missing Axis Value Records",
              location: "STAT.axisValues",
            )]
          end

          issues = []
          format4_entries = false
          StatTable.axis_values(data).each do |value|
            case value.format
            when 4
              coords = value.axis_values.map do |axis_index, raw|
                axis = axes[axis_index]
                raise "Axis not found in STAT table" if axis.nil?

                "#{axis}:#{format_fixed(raw)}"
              end.join(", ")
              name = FontStyle.first_name_string(font, value.value_name_id)
              if name.nil?
                raise "Name reference in STAT table not found in name table"
              end

              format4_entries = true
              issues << issue(
                severity: :info,
                message: "'#{name}' at (#{coords})",
                location: "STAT.axisValues",
              )
            when 1, 2, 3
              process_axis(issues, font, axes, value.axis_index,
                           FontspectorUtil.fixed_f32(value.raw_values[0]),
                           value.value_name_id)
            end
          end
          if format4_entries
            issues << issue(
              severity: :info,
              message: "The GF Axis Registry does not currently contain " \
                       "fallback names for the combination of values for more " \
                       "than a single axis, which is what these 'format 4' " \
                       "entries are designed to describe, so this check will " \
                       "ignore them for now.",
              location: "STAT.axisValues",
            )
          end
          issues
        end

        def self.missing_stat
          issue(
            severity: :error,
            message: "Font is missing STAT table.",
            location: "STAT",
          )
        end
        private_class_method :missing_stat

        def self.process_axis(issues, font, axes, axis_index, axis_value, name_id)
          axis = axes[axis_index]
          raise "Axis not found in STAT table" if axis.nil?
          return if axis == "MORF"

          entry = AxisRegistry.get(axis)
          return unless entry

          name_entry = FontStyle.first_name_string(font, name_id)
          if name_entry.nil?
            raise "Name reference in STAT table not found in name table"
          end

          normalized = FontspectorUtil.normalize_name(name_entry)
          expected = {}
          order = []
          entry.fallbacks.each do |fallback|
            key = FontspectorUtil.normalize_name(fallback.name)
            order << key unless expected.key?(key)
            expected[key] = fallback.value
          end
          if expected.key?(normalized)
            expected_value = expected[normalized]
            return if FontspectorUtil.f32(axis_value) == expected_value

            issues << issue(
              severity: :error,
              message: "Axis Value for '#{axis}':'#{name_entry}' is expected " \
                       "to be '#{FontspectorUtil.f32_to_s(expected_value)}' " \
                       "but this font has " \
                       "'#{FontspectorUtil.f32_to_s(axis_value)}'.",
              location: "STAT.axisValues",
            )
          else
            expected_names = order.join(", ")
            issues << issue(
              severity: :error,
              message: "On the font variation axis '#{axis}', the name " \
                       "'#{name_entry}' is not among the expected ones " \
                       "(#{expected_names}) according to the Google Fonts " \
                       "Axis Registry.",
              location: "STAT.axisValues",
            )
          end
        end
        private_class_method :process_axis

        def self.format_fixed(raw)
          FontspectorUtil.f64_to_s(raw.to_i / 65_536.0)
        end
        private_class_method :format_fixed

        def self.code
          :"googlefonts/STAT/axisregistry"
        end
      end
    end
  end
end
