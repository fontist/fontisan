# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fonts supporting an official Indian language should include the
      # Indian Rupee Sign (U+20B9). Non-Indic fonts missing it get a warning.
      #
      # Port of Fontspector's `rupee` check.
      class RupeeCheck < Check
        RUPEE = 0x20B9
        INDIC_DETECTION_CODEPOINTS = [
          0x0988, # Bengali
          0x0908, # Devanagari
          0x0A88, # Gujarati
          0x0A08, # Gurmukhi
          0x0D08, # Kannada
          0x0B08, # Malayalam
          0xABC8, # Meetei Mayek
          0x1C58, # OlChiki
          0x0B88, # Tamil
          0x0C08, # Telugu
        ].uniq.freeze

        def self.call(font)
          cmap = font.table("cmap")
          mappings = cmap ? cmap.unicode_mappings : {}
          return [] if mappings.key?(RUPEE)

          indic = INDIC_DETECTION_CODEPOINTS.any? { |cp| mappings.key?(cp) }
          if indic
            [issue(severity: :error,
                   message: "Font appears to be an Indic font but is missing the " \
                            "Indian Rupee Sign glyph. Please add a glyph for " \
                            "Indian Rupee Sign (₹) at codepoint U+20B9.",
                   location: "cmap.U+20B9")]
          else
            [issue(severity: :warning,
                   message: "Font is missing the Indian Rupee Sign glyph. Please " \
                            "add a glyph for Indian Rupee Sign (₹) at codepoint " \
                            "U+20B9.",
                   location: "cmap.U+20B9")]
          end
        end

        def self.code
          :rupee
        end
      end
    end
  end
end
