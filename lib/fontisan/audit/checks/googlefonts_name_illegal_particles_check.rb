# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Family names must not contain illegal particles like "VF" or version
      # numbers.
      #
      # Port of Fontspector's `googlefonts/name/illegal_particles` check.
      class GooglefontsNameIllegalParticlesCheck < Check
        ILLEGAL_PARTICLES = ["VF"].freeze
        NAME_IDS = [[1, "FAMILY_NAME"],
                    [16, "TYPOGRAPHIC_FAMILY_NAME"]].freeze

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          issues = []
          NAME_IDS.each do |name_id, label|
            strings_for(name, name_id).each do |value|
              words = value.split(/\s+/)
              particles = words.select { |w| illegal?(w) }
              next if particles.empty?

              cleaned = words.reject { |w| illegal?(w) }.join(" ")
              issues << issue(
                severity: :error,
                message: "Family name '#{value}' (nameID #{label}) contains " \
                         "illegal particle(s): #{particles.join(', ')}. " \
                         "Should be '#{cleaned}'.",
                location: "name",
              )
            end
          end
          issues
        end

        def self.illegal?(word)
          ILLEGAL_PARTICLES.include?(word) || version_number?(word)
        end
        private_class_method :illegal?

        def self.version_number?(word)
          return false unless word.start_with?("v", "V")

          rest = word[1..]
          return false if rest.nil? || rest.empty?

          rest.match?(/\A[0-9][0-9.]*\z/)
        end
        private_class_method :version_number?

        def self.strings_for(name, name_id)
          name.name_records.filter_map do |rec|
            rec.string if rec.name_id == name_id && rec.string
          end
        end
        private_class_method :strings_for

        def self.code
          :"googlefonts/name/illegal_particles"
        end
      end
    end
  end
end
