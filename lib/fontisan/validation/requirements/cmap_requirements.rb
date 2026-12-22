# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # Shared `cmap` model access for the semantic cmap requirements.
      class CmapRequirement < Requirement
        protected

        # The parsed `cmap` table, or nil when absent (the rule is skipped).
        def cmap_of(font)
          table(font, "cmap")
        end

        def mappings(cmap)
          cmap.unicode_mappings
        end
      end

      # `cmap_unicode_mapping`: the chosen cmap subtable maps at least one
      # codepoint.
      class CmapUnicodeMappingRequirement < CmapRequirement
        def evaluate(font)
          cmap = cmap_of(font)
          return [] if cmap.nil? || !mappings(cmap).empty?

          [issue("cmap table has no Unicode mapping", location: "cmap")]
        end
      end

      # `cmap_bmp_coverage`: at least one mapped codepoint is in the BMP.
      class CmapBmpCoverageRequirement < CmapRequirement
        def evaluate(font)
          cmap = cmap_of(font)
          return [] if cmap.nil?

          return [] if mappings(cmap).keys.any? { |cp| cp <= 0xFFFF }

          [issue("cmap table has no BMP coverage", location: "cmap")]
        end
      end

      # `cmap_format4`: a format-4 subtable is present.
      class CmapFormat4Requirement < CmapRequirement
        def evaluate(font)
          cmap = cmap_of(font)
          return [] if cmap.nil? || cmap.has_format_4_subtable?

          [issue("cmap table has no format 4 subtable", location: "cmap")]
        end
      end

      # `cmap_glyph_indices`: every mapped glyph id is below
      # `maxp.num_glyphs`.
      class CmapGlyphIndicesRequirement < CmapRequirement
        def evaluate(font)
          cmap = cmap_of(font)
          return [] if cmap.nil?

          maxp = table(font, "maxp")
          return [] if maxp.nil?

          num_glyphs = maxp.num_glyphs.to_i
          mappings(cmap).sort_by { |cp, _| cp }.each do |cp, gid|
            next if gid < num_glyphs

            return [issue(format("cmap maps U+%<cp>04X to glyph %<gid>d but maxp.num_glyphs is %<n>d",
                                 cp: cp, gid: gid, n: num_glyphs),
                          location: "cmap")]
          end
          []
        end
      end
    end
  end
end
