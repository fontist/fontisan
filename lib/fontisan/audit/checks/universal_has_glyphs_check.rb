# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fontspector's `has_glyphs` check is config-gated and skips without a
      # project configuration; the audit has none, so it reports no issues.
      class UniversalHasGlyphsCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :has_glyphs
        end
      end
    end
  end
end
