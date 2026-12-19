# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fonts should not contain a glyph for the Soft Hyphen (U+00AD);
      # discretionary hyphenation belongs to the shaping engine.
      #
      # Port of Fontspector's `soft_hyphen` check.
      class SoftHyphenCheck < Check
        SOFT_HYPHEN = 0x00AD

        def self.call(font)
          cmap = font.table("cmap")
          return [] unless cmap
          return [] unless cmap.unicode_mappings.key?(SOFT_HYPHEN)

          [issue(severity: :warning,
                 message: "This font has a 'Soft Hyphen' character. The 'Soft " \
                          "Hyphen' character is used to mark a hyphenation " \
                          "possibility within a word, but it is recommended to " \
                          "not include it in the font at all, because " \
                          "discretionary hyphenation should be handled at the " \
                          "level of the shaping engine, not the font.",
                 location: "cmap.U+00AD")]
        end

        def self.code
          :soft_hyphen
        end
      end
    end
  end
end
