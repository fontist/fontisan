# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # GPOS lookup type 7 (contextual positioning) is rarely generated and
      # macOS CoreText does not process it, so fonts containing one can be
      # positioned wrongly.
      #
      # Port of Fontspector's `gpos7` check.
      class Gpos7Check < Check
        GPOS7 = 7

        def self.call(font)
          return [] unless font.has_table?("GPOS")

          gpos = font.table("GPOS")
          return [] unless gpos
          return [] unless Tables::LayoutCommon.lookup_types(gpos).include?(GPOS7)

          [issue(severity: :warning,
                 message: "Font contains a GPOS7 lookup which is not " \
                          "processed by macOS",
                 location: "GPOS.lookups")]
        end

        def self.code
          :gpos7
        end
      end
    end
  end
end
