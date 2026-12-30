# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Named instances of registered axes and the ital/slnt axis ranges must
      # fall within the prescribed ranges.
      #
      # Port of Fontspector's `opentype/fvar/axis_ranges_correct` check.
      class OpentypeFvarAxisRangesCorrectCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          axes = fvar.axes
          axis_tags = axes.map(&:axis_tag)
          issues = []
          fvar.instances.each do |instance|
            name = instance_name(font, instance[:name_id])
            coords = instance[:coordinates] || []
            loc = {}
            axis_tags.each_with_index { |tag, i| loc[tag.to_sym] = coords[i] }
            issues.concat(instance_issues(name, loc))
          end
          issues.concat(axis_issues(axes))
          issues
        end

        def self.instance_issues(name, loc)
          issues = []
          if (wght = loc[:wght]) && !(1.0..1000.0).cover?(wght)
            issues << issue(
              severity: :error,
              message: "Instance #{name} has wght coordinate of " \
                       "#{format_number(wght)}, expected between 1 and 1000",
              location: "fvar.instances",
            )
          end
          if (wdth = loc[:wdth])
            if wdth < 1.0
              issues << issue(
                severity: :error,
                message: "Instance #{name} has wdth coordinate of " \
                         "#{format_number(wdth)}, expected at least 1",
                location: "fvar.instances",
              )
            end
            if wdth > 1000.0
              issues << issue(
                severity: :warning,
                message: "Instance #{name} has wdth coordinate of " \
                         "#{format_number(wdth)}, which is valid but unusual",
                location: "fvar.instances",
              )
            end
          end
          issues
        end
        private_class_method :instance_issues

        def self.axis_issues(axes)
          issues = []
          # Axis bounds are exact 16.16 fixed-point values.
          if (ital = axes.find { |a| a.axis_tag == "ital" }) &&
              !(ital.min_value.zero? && (ital.max_value - 1.0).zero?)
            issues << issue(
              severity: :error,
              message: "The range of values for the \"ital\" axis in this font is " \
                       "#{format_number(ital.min_value)} to " \
                       "#{format_number(ital.max_value)}.\n                    " \
                       "The italic axis range must be 0 to 1, " \
                       "where Roman is 0 and Italic 1.\n                    " \
                       "If you prefer a bigger variation range " \
                       "consider using the \"Slant\" axis instead of \"Italic\".",
              location: "fvar.axes.ital",
            )
          end
          if (slnt = axes.find { |a| a.axis_tag == "slnt" }) &&
              !(slnt.min_value < 0.0 && slnt.max_value >= 0.0)
            issues << issue(
              severity: :warning,
              message: "The range of values for the \"slnt\" axis in this font " \
                       "only allows positive coordinates (from " \
                       "#{format_number(slnt.min_value)} to " \
                       "#{format_number(slnt.max_value)}),\n                    " \
                       "indicating that this may be a back " \
                       "slanted design, which is rare. If that's not the case, " \
                       "then\n                    " \
                       "the \"slnt\" axis should be a range of " \
                       "negative values instead.",
              location: "fvar.axes.slnt",
            )
          end
          issues
        end
        private_class_method :axis_issues

        def self.instance_name(font, name_id)
          name = font.has_table?("name") ? font.table("name") : nil
          if name
            name.decode_all_strings
            value = name.english_name(name_id)
            return value unless value.nil? || value.empty?

            rec = name.name_records.find { |r| r.name_id == name_id && r.string }
            return rec.string if rec
          end
          "Unnamed"
        end
        private_class_method :instance_name

        def self.format_number(value)
          value == value.to_i ? value.to_i.to_s : value.to_s
        end
        private_class_method :format_number

        def self.code
          :"opentype/fvar/axis_ranges_correct"
        end
      end
    end
  end
end
