# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Language shaping needs the external shaperglot engine, Google Fonts
      # glyphset/language data and HarfBuzz shaping for every language, which
      # the per-font fontisan audit does not carry, so no issues are reported.
      #
      # Port of Fontspector's `googlefonts/glyphsets/shape_languages` check.
      class GooglefontsGlyphsetsShapeLanguagesCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/glyphsets/shape_languages"
        end
      end
    end
  end
end
