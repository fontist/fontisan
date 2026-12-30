# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The "Regular" (or "Italic") named instance must have the expected
      # coordinates on registered axes.
      #
      # Port of Fontspector's `opentype/fvar/regular_coords_correct` check.
      class OpentypeFvarRegularCoordsCorrectCheck < Check
        EXPECTATIONS = [["wght", 400.0], ["wdth", 100.0], ["slnt", 0.0],
                        ["ital", 0.0]].freeze

        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          regular = find_regular(font, fvar)
          unless regular
            return [issue(severity: :error,
                          message: "\"Regular\" instance not present.",
                          location: "fvar.instances")]
          end

          issues = []
          EXPECTATIONS.each do |axis, expected|
            actual = regular[axis.to_sym]
            next if actual.nil? || actual == expected

            issues << issue(
              severity: :error,
              message: "Regular instance has #{axis} coordinate of " \
                       "#{format_number(actual)}, expected " \
                       "#{format_number(expected)}",
              location: "fvar.instances",
            )
          end
          actual = regular[:opsz]
          if actual && !(10.0..16.0).cover?(actual)
            issues << issue(
              severity: :warning,
              message: "Regular instance has opsz coordinate of " \
                       "#{format_number(actual)}, expected between 10 and 16",
              location: "fvar.instances",
            )
          end
          issues
        end

        def self.find_regular(font, fvar)
          axes = fvar.axes
          axis_tags = axes.map(&:axis_tag)
          instances = fvar.instances.map do |instance|
            coords = instance[:coordinates] || []
            loc = {}
            axis_tags.each_with_index { |tag, i| loc[tag.to_sym] = coords[i] }
            [instance_name(font, instance[:name_id]), loc]
          end
          ["Regular", "Italic", "Regular Italic"].each do |wanted|
            found = instances.find { |name, _| name == wanted }
            return found[1] if found
          end
          nil
        end
        private_class_method :find_regular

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
          :"opentype/fvar/regular_coords_correct"
        end
      end
    end
  end
end
