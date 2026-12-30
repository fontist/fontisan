# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/metadata/valid_primary_script_language` check.
      #
      # Fontspector applies this check to MDPB side-car files in a
      # collection; the per-font audit has no such file context, so it skips
      # (emits no issues).
      class GooglefontsMetadataValidPrimaryScriptLanguageCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/metadata/valid_primary_script_language"
        end
      end
    end
  end
end
