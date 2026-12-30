# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `family/uniqueness_first_31_characters` check.
      #
      # Fontspector runs this check over a collection of sibling font files; the
      # per-font audit has no collection context, so it skips (emits no issues).
      class FamilyUniquenessFirst31CharactersCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"family/uniqueness_first_31_characters"
        end
      end
    end
  end
end
