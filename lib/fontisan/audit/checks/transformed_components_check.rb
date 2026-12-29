# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Component transforms must not scale, rotate or flip outlines.
      #
      # Port of Fontspector's `transformed_components` check.
      class TransformedComponentsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("glyf")

          is_hinted = font.has_table?("fpgm")
          failures = []
          glyph_outlines(font).each do |gid, glyph|
            next unless glyph.compound?

            glyph.components.each do |component|
              matrix = component.transformation_matrix
              bad = if is_hinted
                      !transform_is_linear?(matrix)
                    else
                      transform_is_semi_flipped?(matrix)
                    end
              next unless bad

              name = GlyphNames.name(font, gid)
              component_name = GlyphNames.name(font, component.glyph_index)
              failures << "#{name} (component #{component_name})"
            end
          end
          return [] if failures.empty?

          bullets = failures.map { |name| "* #{name}" }.join("\n")
          [issue(severity: :error,
                 message: "The following glyphs had components with scaling " \
                          "or rotation or inverted outline direction:\n\n" \
                          "#{bullets}",
                 location: "glyf")]
        end

        def self.glyph_outlines(font)
          accessor = GlyphAccessor.new(font)
          num_glyphs = font.table("maxp")&.num_glyphs.to_i
          out = {}
          num_glyphs.times do |gid|
            glyph = begin
              accessor.glyph_for_id(gid)
            rescue StandardError
              nil
            end
            out[gid] = glyph if glyph
          end
          out
        end
        private_class_method :glyph_outlines

        def self.transform_is_linear?(m)
          # The matrix entries are exact F2Dot14 ratios (multiples of 1/16384);
          # equality is what the transform check means: identity or not.
          m[0].to_r == 1 && m[1].to_r.zero? && m[2].to_r.zero? && m[3].to_r == 1
        end
        private_class_method :transform_is_linear?

        def self.transform_is_semi_flipped?(m)
          m[0] * m[3] < 0.0
        end
        private_class_method :transform_is_semi_flipped?

        def self.code
          :transformed_components
        end
      end
    end
  end
end
