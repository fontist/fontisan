# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # fvar axis and instance name IDs must be in the valid ranges and exist
      # in the name table.
      #
      # Port of Fontspector's `opentype/varfont/valid_nameids` check.
      class OpentypeVarfontValidNameidsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          name = font.has_table?("name") ? font.table("name") : nil
          name&.decode_all_strings
          name_ids = name_ids_in_font(name)
          issues = []
          fvar.axes.each do |axis|
            issues.concat(axis_issues(name, name_ids, axis.axis_name_id))
          end
          fvar.instances.each do |instance|
            issues.concat(instance_issues(name, name_ids, instance[:name_id],
                                          instance[:postscript_name_id]))
          end
          issues
        end

        def self.name_ids_in_font(name)
          return [] unless name

          name.name_records.map(&:name_id)
        end
        private_class_method :name_ids_in_font

        def self.valid_nameid?(value)
          value >= 256 && value < 32_768
        end
        private_class_method :valid_nameid?

        def self.axis_issues(name, name_ids, id)
          issues = []
          unless name_ids.include?(id)
            issues << issue(
              severity: :error,
              message: "Axis name ID #{id} is missing in the name table.",
              location: "fvar.axes",
            )
          end
          unless valid_nameid?(id)
            issues << issue(
              severity: :error,
              message: "Axis name ID #{id} (#{first_name(name, id)}) is out of " \
                       "range. It must be greater than 255 and less than 32768.",
              location: "fvar.axes",
            )
          end
          issues
        end
        private_class_method :axis_issues

        def self.instance_issues(name, name_ids, subfamily_id, ps_id)
          issues = []
          unless name_ids.include?(subfamily_id)
            issues << issue(
              severity: :error,
              message: "Instance subfamily name ID #{subfamily_id} is missing " \
                       "in the name table.",
              location: "fvar.instances",
            )
          end
          if ps_id
            unless name_ids.include?(ps_id)
              issues << issue(
                severity: :error,
                message: "Instance PostScript name ID #{ps_id} is missing in " \
                         "the name table.",
                location: "fvar.instances",
              )
            end
            if ps_id != 6 && !valid_nameid?(ps_id)
              issues << issue(
                severity: :error,
                message: "PostScript name ID #{ps_id} (#{first_name(name, ps_id)}) " \
                         "is out of range. It must be greater than 255 and less " \
                         "than 32768, or 6 or 0xFFFF.",
                location: "fvar.instances",
              )
            end
          end
          unless subfamily_id == 2 || subfamily_id == 17 ||
              valid_nameid?(subfamily_id)
            issues << issue(
              severity: :error,
              message: "Instance subfamily name ID #{subfamily_id} " \
                       "(#{first_name(name, subfamily_id)}) is out of range. It " \
                       "must be greater than 255 and less than 32768.",
              location: "fvar.instances",
            )
          end
          issues
        end
        private_class_method :instance_issues

        def self.first_name(name, name_id)
          return "" unless name

          value = name.english_name(name_id)
          return value unless value.nil? || value.empty?

          rec = name.name_records.find { |r| r.name_id == name_id && r.string }
          (rec&.string).to_s
        end
        private_class_method :first_name

        def self.code
          :"opentype/varfont/valid_nameids"
        end
      end
    end
  end
end
