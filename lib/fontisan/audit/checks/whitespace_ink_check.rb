# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Whitespace glyphs must not contain ink.
      #
      # Port of Fontspector's `whitespace_ink` check.
      class WhitespaceInkCheck < Check
        EXTRA_NON_DRAWING = [0x180E, 0x200B, 0x2028, 0x2029, 0x2060, 0xFEFF].freeze
        BUT_NOT = [0xAD, 0x1680].freeze

        def self.call(font)
          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          return [] unless cmap

          mappings = cmap.unicode_mappings
          inky = mappings.keys.sort.select do |cp|
            (EXTRA_NON_DRAWING.include?(cp) ||
              UnicodeCategories.in_category?("Zs", cp)) &&
              !BUT_NOT.include?(cp)
          end.filter_map do |cp|
            gid = mappings[cp]
            next unless has_ink?(font, gid)

            [cp, gid, GlyphNames.name(font, gid)]
          end
          return [] if inky.empty?

          bullets = inky.map { |_cp, _gid, name| "* #{name}" }.join("\n")
          [issue(severity: :error,
                 message: "The following glyphs have ink; they should be " \
                          "replaced by an empty glyph:\n\n#{bullets}",
                 location: "cmap")]
        end

        def self.has_ink?(font, gid)
          outline = GlyphAccessor.new(font).outline_for_id(gid)
          return false unless outline

          outline.contours.any? { |contour| contour.size >= 2 }
        rescue StandardError
          false
        end
        private_class_method :has_ink?

        def self.code
          :whitespace_ink
        end
      end
    end
  end
end
