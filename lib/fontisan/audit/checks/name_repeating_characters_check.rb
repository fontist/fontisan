# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name table strings should not repeat the same character in a row:
      # a repeated space is an error, a repeated hyphen a warning, repeated
      # letters/digits are fine (e.g. "www"), other repeated characters are
      # informational.
      #
      # Port of Fontspector's `name/repeating_characters` check.
      class NameRepeatingCharactersCheck < Check
        FAIL_CHARS = [" "].freeze
        WARN_CHARS = ["-"].freeze
        PASS_CHARS = Fontisan::RactorSupport.shareable(("a".."z").to_a + ("A".."Z").to_a + ("0".."9").to_a)

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          name.name_records.each_with_object([]) do |rec, issues|
            value = rec.string
            next if value.nil? || value.empty?

            info = "#{rec.platform_id}/#{rec.encoding_id}/" \
                   "#{rec.language_id}/#{rec.name_id}"
            repeated_chars(value).each do |char|
              severity = severity_for(char)
              next unless severity

              issues << issue(
                severity: severity,
                message: "Name table record #{info} has repeated " \
                         "characters `#{char}`:\n`#{value}`",
                location: "name.#{info}",
              )
            end
          end
        end

        # Characters that appear two or more times in a row (each occurrence
        # after the first is reported, as in Fontspector).
        def self.repeated_chars(string)
          chars = string.chars
          repeated = []
          chars.each_cons(2) { |previous, current| repeated << current if current == previous }
          repeated
        end
        private_class_method :repeated_chars

        def self.severity_for(char)
          return :error if FAIL_CHARS.include?(char)
          return :warning if WARN_CHARS.include?(char)
          return nil if PASS_CHARS.include?(char)

          :info
        end
        private_class_method :severity_for

        def self.code
          :"name/repeating_characters"
        end
      end
    end
  end
end
