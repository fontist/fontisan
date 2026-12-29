# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Stricter unitsPerEm criteria for Google Fonts.
      #
      # Port of Fontspector's `googlefonts/unitsperem` check.
      class GooglefontsUnitsperemCheck < Check
        RECOMMENDED = [16, 32, 64, 128, 256, 500, 512, 1000, 1024, 2000,
                       2048].freeze

        def self.call(font)
          upm = font.table("head").units_per_em.to_i
          if upm > 4000
            [issue(severity: :error,
                   message: "Font em size (unitsPerEm) is #{upm} which may be " \
                            "too large (causing filesize bloat), unless you are " \
                            "sure that the detail level in this font requires " \
                            "that much precision.",
                   location: "head.unitsPerEm")]
          elsif upm < 16
            [issue(severity: :error,
                   message: "Font em size (unitsPerEm) is #{upm}. If possible, " \
                            "please consider using 1000. Good values for " \
                            "unitsPerEm, though, are typically these: " \
                            "#{RECOMMENDED.inspect}.",
                   location: "head.unitsPerEm")]
          else
            []
          end
        end

        def self.code
          :"googlefonts/unitsperem"
        end
      end
    end
  end
end
