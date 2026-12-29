# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # GDEF mark-class glyphs should have zero advance width.
      #
      # Port of Fontspector's `opentype/GDEF_spacing_marks` check.
      class OpentypeGdefSpacingMarksCheck < Check
        MARK_CLASS = 3

        def self.call(font)
          hmtx = font.table("hmtx")
          hhea = font.table("hhea")
          maxp = font.table("maxp")
          return [] unless hmtx && hhea && maxp

          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          classes = GdefClasses.glyph_classes(font)
          return [] if classes.empty?

          spacing = classes.select { |gid, cls| cls == MARK_CLASS && positive_width?(hmtx, gid) }
            .keys.sort
          return [] if spacing.empty?

          bullets = spacing.map { |gid| "* #{GlyphNames.name(font, gid)}" }.join("\n")
          [issue(
            severity: :warning,
            message: "The following glyphs seem to be spacing (because they " \
                     "have width > 0 on the hmtx table) so they may be in the " \
                     "GDEF mark glyph class by mistake, or they should have " \
                     "zero width instead:\n\n#{bullets}",
            location: "GDEF.glyphClassDef",
          )]
        end

        def self.positive_width?(hmtx, gid)
          metric = hmtx.metric_for(gid)
          metric ? metric[:advance_width].to_i.positive? : false
        end
        private_class_method :positive_width?

        def self.code
          :"opentype/GDEF_spacing_marks"
        end
      end
    end
  end
end
