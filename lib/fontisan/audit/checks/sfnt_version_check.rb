# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Validates the sfnt version against the font's outline flavour:
      # TrueType-outline fonts (glyf) must use 0x00010000; CFF/CFF2
      # fonts must use 0x4F54544F ('OTTO'). FreeType rejects a mismatch.
      #
      # Port of Fontspector's `sfnt_version` check.
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/otff#table-directory
      class SfntVersionCheck < Check
        TRUETYPE_VERSION = 0x00010000
        CFF_VERSION = 0x4F54544F

        def self.call(font)
          version = font.header.sfnt_version
          if font.has_table?("glyf") && version != TRUETYPE_VERSION
            return [issue(severity: :error,
                          message: "Font with TrueType outlines has incorrect " \
                                   "sfntVersion value 0x#{format('%08X', version)} " \
                                   "(expected 0x00010000)",
                          location: "header.sfntVersion")]
          end
          if (font.has_table?("CFF ") || font.has_table?("CFF2")) &&
              version != CFF_VERSION
            return [issue(severity: :error,
                          message: "Font with CFF data has incorrect sfntVersion " \
                                   "value 0x#{format('%08X', version)} " \
                                   "(expected 'OTTO' 0x4F54544F)",
                          location: "header.sfntVersion")]
          end
          []
        end

        def self.code
          :sfnt_version
        end
      end
    end
  end
end
