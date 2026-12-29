# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The family name must follow the Google Fonts naming guide.
      #
      # Port of Fontspector's `googlefonts/family_name_compliance` check.
      class GooglefontsFamilyNameComplianceCheck < Check
        def self.call(font)
          family_name = best_familyname(font)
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

        def self.best_familyname(font)
          name = font.has_table?("name") ? font.table("name") : nil
          return nil unless name

          name.decode_all_strings
          records = name.name_records
          [21, 16, 1].each do |name_id|
            value = english_or_first(records.select { |r| r.name_id == name_id })
            return value if value
          end
          nil
        end
        private_class_method :best_familyname

        def self.english_or_first(records)
          best = nil
          best_rank = -1
          records.each_with_index do |rec, index|
            lang = language_of(rec)
            string = rec.string || ""
            return string if lang == :en_us

            rank = if lang == :en
                     2
                   elsif lang == :none
                     1
                   elsif index.zero?
                     0
                   end
            next if rank.nil?
            next unless rank > best_rank

            best_rank = rank
            best = string
          end
          best
        end
        private_class_method :english_or_first

        def self.language_of(rec)
          lang = rec.language_id.to_i
          return :other if lang >= 0x8000

          case rec.platform_id
          when 3
            return :en_us if lang == 0x0409
            return :none if lang < 0x0401

            :other
          when 1
            return :none if lang > 151
            return :en if lang.zero?

            :other
          else
            :none
          end
        end
        private_class_method :language_of

        def self.code
          :"googlefonts/family_name_compliance"
        end
      end
    end
  end
end
