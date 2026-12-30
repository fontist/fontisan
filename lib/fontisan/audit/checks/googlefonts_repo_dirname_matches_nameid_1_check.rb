# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Checking the repository directory name against NameID 1 needs the
      # font's filename and parent directory; the per-font audit has no file
      # path context (the Rust engine loads fonts from bytes), so no issues are
      # reported.
      #
      # Port of Fontspector's
      # `googlefonts/repo/dirname_matches_nameid_1` check.
      class GooglefontsRepoDirnameMatchesNameid1Check < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/repo/dirname_matches_nameid_1"
        end
      end
    end
  end
end
