# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # fvar axes must use registered tags in lowercase with the registered
      # name, or unregistered tags in uppercase.
      #
      # Port of Fontspector's `opentype/fvar/registered_axis_tags` check.
      class OpentypeFvarRegisteredAxisTagsCheck < Check
        REGISTERED_AXIS_TAGS = {
          "ital" => "Italic",
          "opsz" => "Optical Size",
          "slnt" => "Slant",
          "wdth" => "Width",
          "wght" => "Weight",
        }.freeze

        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          fvar.axes.flat_map { |axis| issues_for(font, axis) }
        end

        def self.issues_for(font, axis)
          tag = axis.axis_tag
          lower = tag.downcase
          registered_name = REGISTERED_AXIS_TAGS[lower]
          if registered_name
            registered_issues(font, axis, tag, lower, registered_name)
          else
            unregistered_issues(tag)
          end
        end
        private_class_method :issues_for

        def self.registered_issues(font, axis, tag, lower, registered_name)
          issues = []
          if tag != lower
            issues << issue(
              severity: :error,
              message: "The registered axis tag \"#{tag}\" is invalid because " \
                       "it is not in lowercase.",
              location: "fvar.axes.#{tag}",
            )
          end
          axis_name = best_name(font, axis.axis_name_id)
          if axis_name.nil?
            issues << issue(
              severity: :error,
              message: "The axis tag \"#{tag}\" name ID " \
                       "\"#{axis.axis_name_id}\" is missing in the name table.",
              location: "fvar.axes.#{tag}",
            )
          elsif axis_name != registered_name
            issues << issue(
              severity: :warning,
              message: "The registered axis tag \"#{tag}\" has an invalid " \
                       "name \"#{axis_name}\". Expected name is " \
                       "\"#{registered_name}\".",
              location: "fvar.axes.#{tag}",
            )
          end
          issues
        end
        private_class_method :registered_issues

        def self.unregistered_issues(tag)
          if tag != tag.upcase
            return [issue(
              severity: :error,
              message: "The unregistered axis tag \"#{tag}\" is invalid " \
                       "because it is not in uppercase.",
              location: "fvar.axes.#{tag}",
            )]
          end
          [issue(severity: :info,
                 message: "This variable font uses an unregistered axis tag " \
                          "\"#{tag}\".",
                 location: "fvar.axes.#{tag}")]
        end
        private_class_method :unregistered_issues

        def self.best_name(font, name_id)
          return nil unless font.has_table?("name")

          name = font.table("name")
          return nil unless name

          name.decode_all_strings
          value = name.english_name(name_id)
          return value unless value.nil? || value.empty?

          name.name_records.each do |rec|
            next unless rec.name_id == name_id && rec.string

            return rec.string
          end
          nil
        end
        private_class_method :best_name

        def self.code
          :"opentype/fvar/registered_axis_tags"
        end
      end
    end
  end
end
