# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Named instances in variable fonts should carry a PostScript name ID
      # (postScriptNameID; 0xFFFF means absent).
      #
      # Port of Fontspector's `fvar_instance_ps_names` check.
      class FvarInstancePsNamesCheck < Check
        NO_NAME = 0xFFFF

        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          instances = fvar.instances
          return [] if instances.empty?

          name = font.table("name")
          name&.decode_all_strings
          instances.each_with_index.filter_map do |instance, index|
            ps = instance[:postscript_name_id]
            next unless ps.nil? || ps == NO_NAME

            subfamily = name && name.name_records
              .find { |r| r.name_id == instance[:name_id] && r.string }&.string
            subfamily = "instance #{index}" if subfamily.nil? || subfamily.empty?
            issue(severity: :error,
                  message: "Named instance '#{subfamily}' (index #{index}) lacks " \
                           "a PostScript name entry.",
                  location: "fvar.instances.#{index}.postScriptNameID")
          end
        end

        def self.code
          :fvar_instance_ps_names
        end
      end
    end
  end
end
