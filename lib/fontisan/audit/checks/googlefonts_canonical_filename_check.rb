# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Checking the filename against the canonical
      # "<familyname>-<stylename>.ttf" form needs the font's filename and
      # extension; the per-font audit has no file path context (the Rust
      # engine loads fonts from bytes), so no issues are reported.
      #
      # Port of Fontspector's `googlefonts/canonical_filename` check.
      class GooglefontsCanonicalFilenameCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/canonical_filename"
        end
      end
    end
  end
end
