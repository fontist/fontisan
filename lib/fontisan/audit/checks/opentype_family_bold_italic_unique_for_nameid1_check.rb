# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `opentype/family/bold_italic_unique_for_nameid1` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class OpentypeFamilyBoldItalicUniqueForNameid1Check < Check
        def self.call(_font)
          []
        end

        def self.code
          :"opentype/family/bold_italic_unique_for_nameid1"
        end
      end
    end
  end
end
