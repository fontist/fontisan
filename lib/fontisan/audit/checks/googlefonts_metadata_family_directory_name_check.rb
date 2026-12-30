# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/metadata/family_directory_name` check.
      #
      # Fontspector applies this check to MDPB side-car files in a
      # collection; the per-font audit has no such file context, so it skips
      # (emits no issues).
      class GooglefontsMetadataFamilyDirectoryNameCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/metadata/family_directory_name"
        end
      end
    end
  end
end
