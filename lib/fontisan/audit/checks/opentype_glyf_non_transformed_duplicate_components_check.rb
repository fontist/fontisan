# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Glyphs must not have duplicate components at the same coordinates.
      #
      # Port of Fontspector's `opentype/glyf_non_transformed_duplicate_components`
      # check.
      class OpentypeGlyfNonTransformedDuplicateComponentsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("glyf")

          issues = []
          composites(font).each do |gid, glyph|
            seen = {}
            glyph.components.each do |component|
              next unless component.args_are_xy?

              key = [component.glyph_index, component.arg1, component.arg2]
              if seen[key]
                issues << issue(
                  severity: :error,
                  message: "#{GlyphNames.name(font, gid)}: duplicate component " \
                           "#{GlyphNames.name(font, component.glyph_index)} at " \
                           "#{component.arg1},#{component.arg2}. Duplicate " \
                           "components may cause rendering issues.",
                  location: "glyf",
                )
              else
                seen[key] = true
              end
            end
          end
          issues
        end

        def self.composites(font)
          accessor = GlyphAccessor.new(font)
          num_glyphs = font.table("maxp")&.num_glyphs.to_i
          out = {}
          num_glyphs.times do |gid|
            glyph = begin
              accessor.glyph_for_id(gid)
            rescue StandardError
              nil
            end
            out[gid] = glyph if glyph&.compound?
          end
          out
        end
        private_class_method :composites

        def self.code
          :"opentype/glyf_non_transformed_duplicate_components"
        end
      end
    end
  end
end
