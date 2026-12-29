# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # All fvar instance records must have distinct coordinates, subfamily
      # name IDs and postScriptNameID values.
      #
      # Port of Fontspector's `opentype/varfont/distinct_instance_records`
      # check.
      class OpentypeVarfontDistinctInstanceRecordsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          seen = {}
          issues = []
          fvar.instances.each do |instance|
            coords = instance[:coordinates] || []
            key = [coords, instance[:name_id], instance[:postscript_name_id]]
            if seen[key]
              subfamily = first_name(font, instance[:name_id]) ||
                "ID #{instance[:name_id]}"
              issues << issue(
                severity: :warning,
                message: "Instance #{subfamily} with coordinates " \
                         "#{coords.inspect} is duplicated",
                location: "fvar.instances",
              )
            else
              seen[key] = true
            end
          end
          issues
        end

        def self.first_name(font, name_id)
          return nil unless font.has_table?("name")

          name = font.table("name")
          return nil unless name

          name.decode_all_strings
          value = first_decoded(name, name_id)
          value
        end
        private_class_method :first_name

        def self.first_decoded(name, name_id)
          value = name.english_name(name_id)
          return value unless value.nil? || value.empty?

          rec = name.name_records.find { |r| r.name_id == name_id && r.string }
          rec&.string
        end
        private_class_method :first_decoded

        def self.code
          :"opentype/varfont/distinct_instance_records"
        end
      end
    end
  end
end
