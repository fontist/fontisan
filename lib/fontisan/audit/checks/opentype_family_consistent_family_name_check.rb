# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `opentype/family/consistent_family_name` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class OpentypeFamilyConsistentFamilyNameCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"opentype/family/consistent_family_name"
        end
      end
    end
  end
end
