# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `opentype/varfont/family_axis_ranges` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class OpentypeVarfontFamilyAxisRangesCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"opentype/varfont/family_axis_ranges"
        end
      end
    end
  end
end
