# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The PostScript name (name ID 6) may only contain A-Z, a-z, 0-9 and
      # hyphen.
      #
      # Port of Fontspector's `opentype/postscript_name` check.
      class OpentypePostscriptNameCheck < Check
        POSTSCRIPT_NAME_ID = 6

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          name.name_records.filter_map do |rec|
            next unless rec.name_id == POSTSCRIPT_NAME_ID

            value = rec.string
            next if value.nil?
            next if valid?(value)

            issue(severity: :error,
                  message: "PostScript name '#{value}' contains invalid " \
                           "characters",
                  location: "name.nameID.6")
          end
        end

        def self.valid?(value)
          value.bytes.all? do |byte|
            (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) ||
              (byte >= 97 && byte <= 122) || byte == 45
          end
        end
        private_class_method :valid?

        def self.code
          :"opentype/postscript_name"
        end
      end
    end
  end
end
