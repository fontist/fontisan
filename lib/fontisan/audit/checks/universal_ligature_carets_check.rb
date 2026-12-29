# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Ligature glyphs in GDEF must have caret positions defined in the
      # GDEF LigCaretList.
      #
      # Port of Fontspector's `ligature_carets` check.
      class UniversalLigatureCaretsCheck < Check
        LIGATURE_CLASS = 4

        def self.call(font)
          classes = GdefClasses.glyph_classes(font)
          ligature_glyphs = classes.select { |_gid, cls| cls == LIGATURE_CLASS }
            .keys.sort
          return [] if ligature_glyphs.empty?

          carets = GdefClasses.lig_caret_list(font)
          if carets.nil? || !carets[0]
            return [issue(
              severity: :warning,
              message: "This font lacks caret position values for ligature " \
                       "glyphs on its GDEF table.",
              location: "GDEF.ligCaretList",
            )]
          end

          coverage = carets[1]
          missing = ligature_glyphs.reject { |gid| coverage.include?(gid) }
          return [] if missing.empty?

          bullets = missing.map { |gid| "* #{GlyphNames.name(font, gid)}" }.join("\n")
          [issue(
            severity: :warning,
            message: "This font lacks caret positioning values for these " \
                     "ligature glyphs:\n\n#{bullets}",
            location: "GDEF.ligCaretList",
          )]
        end

        def self.code
          :ligature_carets
        end
      end
    end
  end
end
