# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # All fvar instance records must be the same size: either all include a
      # postScriptNameID or none do.
      #
      # Port of Fontspector's `opentype/varfont/same_size_instance_records`
      # check.
      class OpentypeVarfontSameSizeInstanceRecordsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          instances = fvar.instances
          return [] if instances.empty?

          sizes = instances.map { |i| i[:postscript_name_id].nil? }.uniq
          return [] if sizes.size <= 1

          [issue(severity: :error,
                 message: "Instance records don't all have the same size.",
                 location: "fvar.instances")]
        end

        def self.code
          :"opentype/varfont/same_size_instance_records"
        end
      end
    end
  end
end
