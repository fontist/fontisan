# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Small caps (`smcp`) lookups should be defined before ligature
      # (`liga`) lookups, or ligature substitutions can fire inside
      # small-cap text (the classic "WAFFLES" mistake).
      #
      # Port of Fontspector's `smallcaps_before_ligatures` check.
      class SmallcapsBeforeLigaturesCheck < Check
        SMALL_CAPS_TAG = "smcp"
        LIGATURE_TAG = "liga"

        def self.call(font)
          return [] unless font.has_table?("GSUB")

          gsub = font.table("GSUB")
          return [] unless gsub

          entries = Tables::LayoutCommon.feature_table_entries(gsub)
          smcp = lookup_indices(entries, SMALL_CAPS_TAG)
          liga = lookup_indices(entries, LIGATURE_TAG)
          return [] if smcp.empty? || liga.empty?
          return [] if smcp.min < liga.min

          [issue(severity: :error,
                 message: "'smcp' lookups are not defined before 'liga' lookups.",
                 location: "GSUB.features")]
        end

        def self.lookup_indices(entries, tag)
          entries.filter_map do |entry_tag, feature|
            feature.lookup_list_indices if entry_tag == tag && feature
          end.flatten
        end
        private_class_method :lookup_indices

        def self.code
          :smallcaps_before_ligatures
        end
      end
    end
  end
end
