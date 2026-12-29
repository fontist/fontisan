# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # hmtx.numberOfHMetrics must match the CFF and maxp glyph counts.
      #
      # Port of Fontspector's `opentype/hmtx_cff_num_glyphs` check.
      class OpentypeHmtxCffNumGlyphsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("CFF ")
          return [] unless font.has_table?("hmtx")

          hhea = font.table("hhea")
          maxp = font.table("maxp")
          hmtx = font.table("hmtx")
          cff = font.table("CFF ")
          return [] unless hhea && maxp && hmtx && cff

          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          number_of_h_metrics = hmtx.h_metrics.length
          charset = begin
            cff.charset(0)
          rescue StandardError
            nil
          end
          if charset.nil?
            return [issue(
              severity: :error,
              message: "Failed to read the charset of the CFF table. Please " \
                       "inspect the CFF table for correctness.",
              location: "CFF.charset",
            )]
          end
          cff_num_glyphs = charset.glyph_names.length
          if number_of_h_metrics != cff_num_glyphs
            [issue(
              severity: :error,
              message: 'Mismatch in number of glyphs between the "hmtx" table ' \
                       'and the "cff" table.',
              location: "hmtx.numberOfHMetrics",
            )]
          elsif number_of_h_metrics != maxp.num_glyphs
            [issue(
              severity: :error,
              message: 'Mismatch in number of glyphs between the "hmtx" table ' \
                       'and the "maxp" table.',
              location: "hmtx.numberOfHMetrics",
            )]
          else
            []
          end
        end

        def self.code
          :"opentype/hmtx_cff_num_glyphs"
        end
      end
    end
  end
end
