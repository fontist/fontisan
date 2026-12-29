# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Foundry-defined axis tags must be uppercase letters or digits.
      #
      # Port of Fontspector's `opentype/varfont/foundry_defined_tag_name`
      # check.
      class OpentypeVarfontFoundryDefinedTagNameCheck < Check
        REGISTERED_AXIS_TAGS = %w[ital opsz slnt wdth wght].freeze

        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          fvar.axes.flat_map { |axis| issues_for(axis.axis_tag) }
        end

        def self.issues_for(tag)
          return [] if REGISTERED_AXIS_TAGS.include?(tag)

          issues = []
          lower = tag.downcase
          if REGISTERED_AXIS_TAGS.include?(lower)
            issues << issue(
              severity: :warning,
              message: "Foundry-defined axis tag #{tag} is similar to a " \
                       "registered tag name #{lower}, consider renaming. If " \
                       "this tag was meant to be a registered tag, please use " \
                       "all lowercase letters in the tag name.",
              location: "fvar.axes.#{tag}",
            )
          end
          first = tag[0]
          if first.nil? || !first.match?(/[A-Z]/)
            issues << issue(
              severity: :error,
              message: "Foundry-defined axis tag #{tag} must begin with an " \
                       "uppercase letter",
              location: "fvar.axes.#{tag}",
            )
          elsif !tag.match?(/\A[A-Z0-9]*\z/)
            issues << issue(
              severity: :error,
              message: "Foundry-defined axis tag #{tag} must begin with an " \
                       "uppercase letter and contain only uppercase letters " \
                       "or digits.",
              location: "fvar.axes.#{tag}",
            )
          end
          issues
        end
        private_class_method :issues_for

        def self.code
          :"opentype/varfont/foundry_defined_tag_name"
        end
      end
    end
  end
end
