# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Small caps glyphs must be available when the font declares the smcp
      # or c2sc OpenType features.
      #
      # Port of Fontspector's `missing_small_caps_glyphs` check.
      class MissingSmallCapsGlyphsCheck < Check
        def self.call(font)
          smcp_lookups = LayoutData.feature_lookup_indices(font, "smcp")
          c2sc_lookups = LayoutData.feature_lookup_indices(font, "c2sc")
          return [] if smcp_lookups.empty? && c2sc_lookups.empty?

          mappings = OutlineGeometry.unicode_mappings(font)
          names = GlyphNames.table(font)
          problems = []
          [["smcp", smcp_lookups, :lower, "missing-smcp-lowercase"],
           ["c2sc", c2sc_lookups, :upper, "missing-c2sc-uppercase"]].each do |feature, lookups, category, _code|
            glyphset = {}
            mappings.each do |cp, gid|
              glyphset[gid] = true if char_in_category?(cp, category)
            end
            LayoutData.lhs_glyphs(font, lookups).each do |gid|
              glyphset.delete(gid)
            end
            next if glyphset.empty?

            bullets = glyphset.keys.sort.map { |gid| "* #{names.name(gid)}" }
            problems << issue(
              severity: :error,
              message: "The following letters did not take part in " \
                       "#{feature} substitutions:\n\n#{bullets.join("\n")}",
              location: "GSUB.features",
            )
          end
          problems
        end

        def self.char_in_category?(cp, category)
          return false unless cp.is_a?(Integer) && cp >= 0 && cp <= 0x10FFFF
          return false if cp >= 0xD800 && cp <= 0xDFFF

          if category == :lower
            Unicode17.lower_letter?(cp)
          else
            Unicode17.upper_letter?(cp)
          end
        end
        private_class_method :char_in_category?

        def self.code
          :missing_small_caps_glyphs
        end
      end
    end
  end
end
