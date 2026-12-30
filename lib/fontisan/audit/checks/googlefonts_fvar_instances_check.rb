# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # fvar named instance coordinates and names must match the Google Fonts
      # instance guidelines.
      #
      # Port of Fontspector's `googlefonts/fvar_instances` check.
      class GooglefontsFvarInstancesCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          axes = ExpectedFont.font_axes(font)
          return [] if axes.any? { |axis| axis.tag == "MORF" }

          current = current_instances(font, axes)
          name_result = ExpectedFont.build_name_table(font)
          expected = expected_instances(
            name_result.name_table, axes
          )

          done = {}
          rows = []
          (current.keys + expected.keys).each do |name|
            next if done[name]

            done[name] = true
            row = { name: name }
            row[:current] = format_coords(current[name]) if current.key?(name)
            row[:expected] = format_coords(expected[name]) if expected.key?(name)
            rows << row
          end
          rows = rows.each_with_index.sort_by do |row, index|
            expected_value = row[:expected]
            [expected_value.nil? ? 0 : 1, expected_value.to_s, index]
          end.map(&:first)

          expected_names = expected.keys
          current_names = current.keys
          missing_names = expected_names - current_names
          new_names = current_names - expected_names
          same_names = current_names.select { |name| expected.key?(name) }
          wght_wrong = expected.values.all? { |coords| coords.key?("wght") } &&
            same_names.any? do |name|
              current[name]["wght"] != expected[name]["wght"]
            end

          md_rows = rows.map do |row|
            [
              row[:name],
              row[:current] || "N/A",
              row[:expected] || "N/A",
            ]
          end
          table = FontspectorUtil.markdown_table(
            ["Name", "current", "expected"], md_rows
          )
          if wght_wrong || !missing_names.empty? || !new_names.empty?
            hints = []
            hints << "- Add missing instances" unless missing_names.empty?
            hints << "- Delete additional instances" unless new_names.empty?
            hints << "- wght coordinates are wrong for some instances" if wght_wrong
            [issue(
              severity: :error,
              message: "fvar instances are incorrect:\n\n" \
                       "#{hints.join("\n")}\n\n#{table}\n\n",
              location: "fvar.instances",
            )]
          elsif same_names.any? { |name| current[name] != expected[name] }
            [issue(
              severity: :warning,
              message: "fvar instance coordinates for non-wght axes are not " \
                       "the same as the fvar defaults. This may be " \
                       "intentional so please check with the font author:" \
                       "\n\n#{table}\n\n",
              location: "fvar.instances",
            )]
          else
            []
          end
        end

        def self.current_instances(font, axes)
          fvar = font.table("fvar")
          ordered = {}
          fvar.instances.each do |instance|
            name = FontStyle.english_or_first_string(font, instance[:name_id]) || "Unnamed"
            coords = {}
            instance[:coordinates].to_a.each_with_index do |raw, index|
              axis = axes[index]
              next unless axis && !raw.nil?

              coords[axis.tag] = FontspectorUtil.f32(raw)
            end
            ordered[name] = coords
          end
          ordered
        end
        private_class_method :current_instances

        def self.expected_instances(name_table, axes)
          ordered = {}
          ExpectedFont.build_fvar_instances(name_table, axes).each do |instance|
            ordered[instance.name] = instance.coords
          end
          ordered
        end
        private_class_method :expected_instances

        def self.format_coords(coords)
          coords.keys.sort.map do |tag|
            "#{tag}=#{FontspectorUtil.f32_to_s(coords[tag])}"
          end.join(", ")
        end
        private_class_method :format_coords

        def self.code
          :"googlefonts/fvar_instances"
        end
      end
    end
  end
end
