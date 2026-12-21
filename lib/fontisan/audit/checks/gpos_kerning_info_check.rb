# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Ratioinal fonts keep kerning in the GPOS table (a PairPos lookup);
      # monospaced fonts are skipped.
      #
      # Port of Fontspector's `gpos_kerning_info` check.
      class GposKerningInfoCheck < Check
        PAIR_POSITIONING = 2

        def self.call(font)
          post = font.has_table?("post") ? font.table("post") : nil
          return [] if post && post.is_fixed_pitch.to_i != 0

          gpos = font.has_table?("GPOS") ? font.table("GPOS") : nil
          types = gpos ? Tables::LayoutCommon.lookup_types(gpos) : []
          return [] if types.include?(PAIR_POSITIONING)

          [issue(severity: :warning,
                 message: "GPOS table lacks kerning information.",
                 location: "GPOS.lookups")]
        end

        def self.code
          :gpos_kerning_info
        end
      end
    end
  end
end
