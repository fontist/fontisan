# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Stylistic sets (`ss01`..`ss20`) should carry a description string in
      # their feature parameters so authoring programs can tell users what
      # each set offers.
      #
      # Port of Fontspector's `stylisticset_description` check.
      class StylisticsetDescriptionCheck < Check
        STYLISTIC_SET_PREFIX = "ss"

        def self.call(font)
          return [] unless font.has_table?("GSUB")

          gsub = font.table("GSUB")
          return [] unless gsub

          warned = {}
          Tables::LayoutCommon.feature_table_entries(gsub).filter_map do |tag, feature|
            next unless missing_description?(tag, feature)
            next if warned[tag]

            warned[tag] = true
            issue(severity: :warning,
                  message: "The stylistic set #{tag} lacks a description " \
                           "string in the name table",
                  location: "GSUB.#{tag}")
          end
        end

        def self.missing_description?(tag, feature)
          tag.start_with?(STYLISTIC_SET_PREFIX) &&
            feature && feature.feature_params_offset.to_i.zero?
        end
        private_class_method :missing_description?

        def self.code
          :stylisticset_description
        end
      end
    end
  end
end
