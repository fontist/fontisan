# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Glyphs must not have components which are themselves components.
      #
      # Port of Fontspector's `nested_components` check.
      class NestedComponentsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("glyf")

          outlines = glyph_outlines(font)
          return [] if outlines.empty?

          composites = {}
          outlines.each do |gid, glyph|
            composites[gid] = true if glyph.compound?
          end
          failures = []
          outlines.each do |gid, glyph|
            next unless glyph.compound?
            next unless glyph.components.any? { |c| composites.key?(c.glyph_index) }

            failures << GlyphNames.name(font, gid)
          end
          return [] if failures.empty?

          bullets = failures.map { |name| "* #{name}" }.join("\n")
          [issue(severity: :error,
                 message: "The following glyphs have components which are " \
                          "themselves component glyphs:\n\n#{bullets}",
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

        def self.code
          :nested_components
        end
      end
    end
  end
end
