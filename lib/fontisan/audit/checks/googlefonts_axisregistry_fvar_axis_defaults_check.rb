# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Each fvar axis default value must be a registered fallback position of
      # that axis in the Google Fonts Axis Registry.
      #
      # Port of Fontspector's
      # `googlefonts/axisregistry/fvar_axis_defaults` check.
      class GooglefontsAxisregistryFvarAxisDefaultsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          fvar.axes.filter_map do |axis|
            issue_for(axis)
          end
        end

        def self.issue_for(axis)
          tag = axis.axis_tag.to_s
          entry = AxisRegistry.get(tag)
          return nil unless entry

          fallbacks = entry.fallbacks.map(&:value)
          default = axis.default_value
          return nil if fallbacks.include?(default)

          formatted = fallbacks.map { |v| AxisRegistry.format_number(v) }
          message = "The defaul value #{tag}:" \
                    "#{AxisRegistry.format_number(default)} is not " \
                    "registered as an axis fallback name on the Google " \
                    "Axis Registry.\n\tYou should consider suggesting the " \
                    "addition of this value to the registry or adopted " \
                    "one of the existing fallback names for this axis:\n\t" \
                    "#{formatted.join(', ')}"
          issue(
            severity: :error,
            message: message,
            location: "fvar.axes.#{tag}",
          )
        end
        private_class_method :issue_for

        def self.code
          :"googlefonts/axisregistry/fvar_axis_defaults"
        end
      end
    end
  end
end
