# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Every name ID referenced by an fvar named instance must exist in
      # the name table.
      #
      # Port of Fontspector's `fvar_name_entries` check.
      class FvarNameEntriesCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          name = font.table("name")
          return [] unless fvar && name

          ids = name.name_records.map(&:name_id)
          axes = fvar.axes
          fvar.instances.filter_map do |instance|
            name_id = instance[:name_id]
            next if ids.include?(name_id)

            loc = axes.each_with_index.map do |axis, i|
              axis_name = name.english_name(axis.axis_name_id) || "????"
              "#{axis_name}=#{instance[:coordinates][i]}"
            end.join(" ")
            issue(severity: :error,
                  message: "Named instance with coordinates '#{loc}' lacks an " \
                           "entry on the name table (nameID=#{name_id}).",
                  location: "fvar.instances.nameID.#{name_id}")
          end
        end

        def self.code
          :fvar_name_entries
        end
      end
    end
  end
end
