# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # TrueType-outline fonts must use maxp version 1.0; CFF-outline fonts
      # must use version 0.5.
      #
      # Port of Fontspector's `opentype/maxp_version` check.
      class OpentypeMaxpVersionCheck < Check
        VERSION_1_0 = 0x0001_0000
        VERSION_0_5 = 0x0000_5000

        def self.call(font)
          maxp = font.table("maxp")
          if font.has_table?("glyf")
            return [] if maxp.version_raw == VERSION_1_0

            return [issue(severity: :error,
                          message: "maxp table version is 1.0, but should be " \
                                   "0.5 for CFF outlines",
                          location: "maxp.version")]
          end
          return [] if maxp.version_raw == VERSION_0_5

          [issue(severity: :error,
                 message: "maxp table version is 0.5, but should be 1.0 for " \
                          "TrueType outlines",
                 location: "maxp.version")]
        end

        def self.code
          :"opentype/maxp_version"
        end
      end
    end
  end
end
