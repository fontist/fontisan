# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Every letter mapped in the cmap should have its case-swapped
      # counterpart mapped too (with a fixed list of exceptions).
      #
      # Port of Fontspector's `case_mapping` check.
      class CaseMappingCheck < Check
        EXCEPTIONS = [
          0x0192, 0x00B5, 0x03C0, 0x2126, 0x03BC, 0x03A9, 0x0394, 0x0251,
          0x0261, 0x00FF, 0x0250, 0x025C, 0x0252, 0x0271, 0x0282, 0x029E,
          0x0287, 0x0127, 0x0140, 0x023F, 0x0240, 0x026B
        ].freeze

        def self.call(font)
          mappings = OutlineGeometry.unicode_mappings(font)
          codepoints = mappings.map(&:first)
          present = {}
          codepoints.each { |cp| present[cp] = true }
          problems = []
          codepoints.each do |cp|
            next if EXCEPTIONS.include?(cp)
            next unless UnicodeCategories.letter?(cp)

            swapped = swapcase(cp)
            next unless swapped
            next if present[swapped]

            problems << issue(
              severity: :error,
              message: format("Missing case-swapping counterpart for U+%04X", cp),
              location: "cmap",
            )
          end
          problems
        end

        # The single-character case swap, or nil when the character is not
        # cased or its mapping is multi-character (fixed Unicode 17 data).
        def self.swapcase(cp)
          Unicode17.swap_case(cp)
        end
        private_class_method :swapcase

        def self.code
          :case_mapping
        end
      end
    end
  end
end
