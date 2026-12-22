# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # PostScript name records (name IDs 6 and 20) must use only printable
      # ASCII except "[]{}()<>/%"; the variations PostScript name prefix
      # (name ID 25) must be ASCII alphanumeric only.
      #
      # Port of Fontspector's `name/char_restrictions` check.
      class NameCharRestrictionsCheck < Check
        VARIATIONS_POSTSCRIPT_NAME_PREFIX = 25
        BAD_CHARS = Fontisan::RactorSupport.shareable("[]{}()<>/%".chars)

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          issues = []
          [Tables::Name::POSTSCRIPT_NAME, Tables::Name::POSTSCRIPT_CID].each do |id|
            name.name_records.each do |rec|
              next unless rec.name_id == id

              value = rec.string.to_s
              next unless bad_postscript_char?(value)

              issues << issue(severity: :error,
                              message: "Some namerecords with ID=#{id} " \
                                       "(PostScript name) '#{value}' contain " \
                                       "disallowed characters.",
                              location: "name.nameID.#{id}")
            end
          end
          name.name_records.each do |rec|
            next unless rec.name_id == VARIATIONS_POSTSCRIPT_NAME_PREFIX

            value = rec.string.to_s
            next if value.chars.all? { |c| c.ascii_only? && c.match?(/[A-Za-z0-9]/) }

            issues << issue(severity: :error,
                            message: "Some namerecords with ID=" \
                                     "#{VARIATIONS_POSTSCRIPT_NAME_PREFIX} " \
                                     "(Variations PostScript Name Prefix) " \
                                     "'#{value}' contain disallowed characters.",
                            location: "name.nameID.#{VARIATIONS_POSTSCRIPT_NAME_PREFIX}")
          end
          issues
        end

        def self.bad_postscript_char?(value)
          value.chars.any? do |c|
            !c.ascii_only? || c.ord < 0x20 || c.ord == 0x7F ||
              BAD_CHARS.include?(c)
          end
        end
        private_class_method :bad_postscript_char?

        def self.code
          :"name/char_restrictions"
        end
      end
    end
  end
end
