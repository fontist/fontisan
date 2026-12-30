# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Name table strings must not contain the "Reserved Font Name" clause.
      #
      # Port of Fontspector's `googlefonts/name/rfn` check.
      class GooglefontsNameRfnCheck < Check
        RFN_RE = /with [Rr]eserved [Ff]ont [Nn]ame (.*?)\./
        OFL_FAQ = "This license is copied below, and is also available with a FAQ"

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          family = best_family_name(name)
          raise "No name ID 1" if family.nil?

          issues = []
          name.name_records.each do |rec|
            value = rec.string
            next if value.nil?
            next if value.include?(OFL_FAQ)

            match = RFN_RE.match(value)
            next unless match

            rfn_string = match[1]
            issues << if family.include?(rfn_string)
                        issue(
                          severity: :error,
                          message: "Name table entry contains \"Reserved Font Name\":\n" \
                                   "\t\"#{value}\"\n\nThis is bad except in a few " \
                                   "specific rare cases.",
                          location: "name",
                        )
                      else
                        issue(
                          severity: :warning,
                          message: "Name table entry contains \"Reserved Font Name\" " \
                                   "for a family name (#{rfn_string}) that differs from " \
                                   "the currently used family name (#{family}), which is " \
                                   "fine.",
                          location: "name",
                        )
                      end
          end
          issues
        end

        def self.best_family_name(name)
          value = name.english_name(1)
          return value unless value.nil? || value.empty?

          rec = name.name_records.find { |r| r.name_id == 1 && r.string }
          rec&.string
        end
        private_class_method :best_family_name

        def self.code
          :"googlefonts/name/rfn"
        end
      end
    end
  end
end
