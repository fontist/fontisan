# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # hhea.advanceWidthMax must equal the maximum advance width in hmtx.
      #
      # Port of Fontspector's `opentype/maxadvancewidth` check.
      class OpentypeMaxadvancewidthCheck < Check
        def self.call(font)
          hhea = font.table("hhea")
          hmtx = font.table("hmtx")
          maxp = font.table("maxp")
          hhea_max = hhea.advance_width_max
          unless hmtx.parsed?
            hmtx.parse_with_context(hhea.number_of_h_metrics,
                                    maxp.num_glyphs)
          end
          hmtx_max = hmtx.h_metrics.map { |m| m[:advance_width].to_i }.max || 0
          return [] if hmtx_max == hhea_max

          [issue(severity: :error,
                 message: "AdvanceWidthMax mismatch: expected #{hmtx_max} from " \
                          "hmtx; got #{hhea_max} for hhea",
                 location: "hhea.advanceWidthMax")]
        end

        def self.code
          :"opentype/maxadvancewidth"
        end
      end
    end
  end
end
