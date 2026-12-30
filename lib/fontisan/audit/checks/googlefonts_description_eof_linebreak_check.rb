# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/description/eof_linebreak` check.
      #
      # Fontspector applies this check to DESC side-car files in a
      # collection; the per-font audit has no such file context, so it skips
      # (emits no issues).
      class GooglefontsDescriptionEofLinebreakCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/description/eof_linebreak"
        end
      end
    end
  end
end
