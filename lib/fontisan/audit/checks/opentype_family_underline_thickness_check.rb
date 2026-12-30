# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `opentype/family/underline_thickness` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class OpentypeFamilyUnderlineThicknessCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"opentype/family/underline_thickness"
        end
      end
    end
  end
end
