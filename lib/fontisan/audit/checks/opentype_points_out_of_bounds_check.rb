# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Every point of a simple glyph must lie inside the glyph's bounding box.
      #
      # Port of Fontspector's `opentype/points_out_of_bounds` check.
      class OpentypePointsOutOfBoundsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("glyf")

          issues = []
          accessor = GlyphAccessor.new(font)
          num_glyphs = font.table("maxp")&.num_glyphs.to_i
          num_glyphs.times do |gid|
            glyph = begin
              accessor.glyph_for_id(gid)
            rescue StandardError
              nil
            end
            next unless glyph&.simple?

            name = GlyphNames.name(font, gid)
            glyph.x_coordinates.each_with_index do |x, i|
              y = glyph.y_coordinates[i]
              if x < glyph.x_min || x > glyph.x_max
                issues << issue(
                  severity: :warning,
                  message: "#{name} (x=#{x}, bounds are #{glyph.x_min}<->#{glyph.x_max})",
                  location: "glyf",
                )
              end
              next unless y < glyph.y_min || y > glyph.y_max

              issues << issue(
                severity: :warning,
                message: "#{name} (y=#{y}, bounds are #{glyph.y_min}<->#{glyph.y_max})",
                location: "glyf",
              )
            end
          end
          issues
        end

        def self.code
          :"opentype/points_out_of_bounds"
        end
      end
    end
  end
end
