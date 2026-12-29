# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The family name must follow the Google Fonts naming guide.
      #
      # Port of Fontspector's `googlefonts/family_name_compliance` check.
      class GooglefontsFamilyNameComplianceCheck < Check
        def self.call(font)
          family_name = FontFacts.best_familyname(font)
          raise "Couldn't determine family name" if family_name.nil?

          family_name = family_name.delete_suffix(" SC")
          problems = []
          if camelcased?(family_name) &&
              !GooglefontsData::CAMELCASE_EXCEPTIONS.include?(family_name)
            problems << issue(
              severity: :error,
              message: "\"#{family_name}\" is a CamelCased name. To solve " \
                       "this, simply use spaces instead in the font name.",
              location: "name.nameID.1",
            )
          end
          if abbreviated?(family_name) &&
              GooglefontsData::ABBREVIATION_EXCEPTIONS.none? { |e| family_name.include?(e) }
            problems << issue(
              severity: :error,
              message: "\"#{family_name}\" contains an abbreviation.",
              location: "name.nameID.1",
            )
          end
          forbidden = family_name.chars
            .reject { |c| c.match?(/[A-Za-z0-9 ]/) }
            .uniq
            .sort
            .join
          unless forbidden.empty?
            problems << issue(
              severity: :error,
              message: "\"#{family_name}\" contains the following characters " \
                       "which are not allowed: \"#{forbidden}\".",
              location: "name.nameID.1",
            )
          end
          unless family_name.match?(/\A[A-Z]/)
            problems << issue(
              severity: :error,
              message: "\"#{family_name}\" doesn't start with an uppercase letter.",
              location: "name.nameID.1",
            )
          end
          problems
        end

        def self.camelcased?(family_name)
          name = family_name.delete_suffix(" SC")
          name.chars.each_cons(2).any? do |a, b|
            a.match?(/[a-z]/) && b.match?(/[A-Z]/)
          end
        end
        private_class_method :camelcased?

        def self.abbreviated?(family_name)
          family_name.chars.each_cons(2).any? do |a, b|
            a.match?(/[A-Z]/) && b.match?(/[A-Z]/)
          end
        end
        private_class_method :abbreviated?

        def self.code
          :"googlefonts/family_name_compliance"
        end
      end
    end
  end
end
