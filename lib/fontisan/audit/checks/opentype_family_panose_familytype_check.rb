# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `opentype/family/panose_familytype` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class OpentypeFamilyPanoseFamilytypeCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"opentype/family/panose_familytype"
        end
      end
    end
  end
end
