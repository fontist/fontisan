# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # A default instance record (coordinates equal to the axes' defaults)
      # must carry name IDs matching the font's subfamily and PostScript
      # names.
      #
      # Port of Fontspector's `opentype/varfont/valid_default_instance_nameids`
      # check.
      class OpentypeVarfontValidDefaultInstanceNameidsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          name = font.has_table?("name") ? font.table("name") : nil
          name&.decode_all_strings
          name2 = first_name(name, 2).to_s
          name6 = first_name(name, 6).to_s
          name17 = first_name(name, 17).to_s
          subfamily_name = name17.empty? ? name2 : name17
          has_ps = fvar.instances.any? { |i| !i[:postscript_name_id].nil? }
          axes = fvar.axes
          issues = []
          default_found = false
          fvar.instances.each_with_index do |instance, index|
            coords = instance[:coordinates] || []
            defaults = axes.each_with_index.all? do |axis, i|
              coords[i] == axis.default_value
            end
            next unless defaults

            default_found = true
            sub = first_name(name, instance[:name_id]) || "instance #{index + 1}"
            ps_id = instance[:postscript_name_id]
            ps_name = ps_id ? first_name(name, ps_id) : nil
            ps_name = "None" if ps_name.nil?
            if !name17.empty? && sub != subfamily_name
              issues << wrong_subfamily_17(sub, subfamily_name, name17)
            elsif name17.empty? && sub != subfamily_name
              issues << wrong_subfamily_no17(sub, subfamily_name)
            end
            if has_ps && ps_name != name6
              issues << issue(
                severity: :error,
                message: "#{sub} instance has the same coordinates as the " \
                         "default instance; its postscript name should be " \
                         "#{name6} instead of #{ps_name}.",
                location: "fvar.instances",
              )
            end
          end
          unless default_found
            issues << issue(severity: :error,
                            message: "The font does not have a default instance.",
                            location: "fvar.instances")
          end
          issues
        end

        def self.wrong_subfamily_17(sub, family, name17)
          issue(
            severity: :error,
            message: "#{sub} instance has the same coordinates as the default " \
                     "instance; its subfamily name should be #{family}.\n\n" \
                     "Note: It is alternatively possible that Name ID 17 is " \
                     "incorrect, and should be set to the default instance " \
                     "subfamily name, #{family}, rather than '#{name17}'. If the " \
                     "default instance is #{sub}, NameID 17 is probably the " \
                     "problem.",
            location: "fvar.instances",
          )
        end
        private_class_method :wrong_subfamily_17

        def self.wrong_subfamily_no17(sub, family)
          issue(
            severity: :error,
            message: "#{sub} instance has the same coordinates as the default " \
                     "instance; its subfamily name should be #{family}.\n\n" \
                     "Note: If the default instance really is meant to be " \
                     "called #{sub}, the problem may be that the font lacks " \
                     "NameID 17, which should probably be present and set to " \
                     "#{sub}.",
            location: "fvar.instances",
          )
        end
        private_class_method :wrong_subfamily_no17

        def self.first_name(name, name_id)
          return nil unless name

          value = name.english_name(name_id)
          return value unless value.nil? || value.empty?

          rec = name.name_records.find { |r| r.name_id == name_id && r.string }
          rec&.string
        end
        private_class_method :first_name

        def self.code
          :"opentype/varfont/valid_default_instance_nameids"
        end
      end
    end
  end
end
