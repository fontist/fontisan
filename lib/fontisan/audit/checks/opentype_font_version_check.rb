# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # head.fontRevision and name ID 5 must agree.
      #
      # Port of Fontspector's `opentype/font_version` check.
      class OpentypeFontVersionCheck < Check
        def self.call(font)
          head_version = font.table("head").font_revision
          name = font.table("name")
          version_string = if name
                             name.decode_all_strings
                             value = name.english_name(5)
                             value = first_string(name, 5) if value.nil? || value.empty?
                             value
                           end
          raise "No name ID 5" if version_string.nil?

          parsed = parse_version(version_string)
          raise "No version string in name table" if parsed.empty?

          begin
            name_version = Float(parsed)
          rescue ArgumentError
            raise "Could not parse name ID 5 version as float: invalid float literal"
          end
          warn_tolerance = 1.0 / 65_536
          fail_tolerance = 1.0 / 2000
          diff = (head_version - name_version).abs
          if diff > fail_tolerance
            [issue(severity: :error,
                   message: mismatch_message(head_version, name_version),
                   location: "head.fontRevision/name.nameID.5")]
          elsif diff >= warn_tolerance
            [issue(severity: :warning,
                   message: mismatch_message(head_version, name_version),
                   location: "head.fontRevision/name.nameID.5")]
          else
            []
          end
        end

        def self.first_string(name, name_id)
          rec = name.name_records.find { |r| r.name_id == name_id && r.string }
          rec&.string
        end
        private_class_method :first_string

        def self.parse_version(value)
          result = +""
          periods = 0
          value.each_char do |char|
            if /[0-9]/.match?(char)
              result << char
            elsif char == "."
              periods += 1
              break if periods > 1

              result << char
            elsif result.empty?
              next
            else
              break
            end
          end
          result
        end
        private_class_method :parse_version

        def self.mismatch_message(head_version, name_version)
          "Font version mismatch: head table: " \
            "#{format_number(head_version)}, name table: " \
            "#{format_number(name_version)}"
        end
        private_class_method :mismatch_message

        def self.format_number(value)
          value == value.to_i ? value.to_i.to_s : value.to_s
        end
        private_class_method :format_number

        def self.code
          :"opentype/font_version"
        end
      end
    end
  end
end
