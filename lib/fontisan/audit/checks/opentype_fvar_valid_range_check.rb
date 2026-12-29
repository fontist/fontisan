# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Each fvar axis must have maxValue > minValue and a default value inside
      # [minValue, maxValue].
      #
      # Port of Fontspector's `opentype/fvar/valid_range` check.
      class OpentypeFvarValidRangeCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          fvar.axes.flat_map do |axis|
            issues_for(axis)
          end
        end

        def self.issues_for(axis)
          tag = axis.axis_tag
          min = axis.min_value
          default = axis.default_value
          max = axis.max_value
          issues = []
          if max <= min
            issues << issue(
              severity: :error,
              message: "The '#{tag}' axis has maxValue (#{format_number(max)}) " \
                       "<= minValue (#{format_number(min)}). This defines no " \
                       "usable variation range.",
              location: "fvar.axes.#{tag}",
            )
          end
          if default < min || default > max
            issues << issue(
              severity: :error,
              message: "The default value (#{format_number(default)}) for the " \
                       "'#{tag}' axis is outside the range " \
                       "[#{format_number(min)}, #{format_number(max)}].",
              location: "fvar.axes.#{tag}",
            )
          end
          issues
        end
        private_class_method :issues_for

        def self.format_number(value)
          value == value.to_i ? value.to_i.to_s : value.to_s
        end
        private_class_method :format_number

        def self.code
          :"opentype/fvar/valid_range"
        end
      end
    end
  end
end
