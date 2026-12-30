# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Each fvar axis range must stay within the bounds registered for that
      # axis in the Google Fonts Axis Registry.
      #
      # Port of Fontspector's `googlefonts/axisregistry/fvar_axis_ranges`
      # check.
      class GooglefontsAxisregistryFvarAxisRangesCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          fvar.axes.flat_map { |axis| axis_issues(axis) }
        end

        def self.axis_issues(axis)
          tag = axis.axis_tag.to_s
          entry = AxisRegistry.get(tag)
          return [] unless entry

          issues = []
          minimum = axis.min_value
          if minimum < entry.min_value
            issues << issue(
              severity: :error,
              message: "The '#{tag}' (#{entry.display_name}) axis minimum " \
                       "value #{AxisRegistry.format_number(minimum)} is " \
                       "below the Google Fonts Axis Registry minimum of " \
                       "#{AxisRegistry.format_number(entry.min_value)}.",
              location: "fvar.axes.#{tag}",
            )
          end
          maximum = axis.max_value
          if maximum > entry.max_value
            issues << issue(
              severity: :error,
              message: "The '#{tag}' (#{entry.display_name}) axis maximum " \
                       "value #{AxisRegistry.format_number(maximum)} exceeds " \
                       "the Google Fonts Axis Registry maximum of " \
                       "#{AxisRegistry.format_number(entry.max_value)}.",
              location: "fvar.axes.#{tag}",
            )
          end
          issues
        end
        private_class_method :axis_issues

        def self.code
          :"googlefonts/axisregistry/fvar_axis_ranges"
        end
      end
    end
  end
end
