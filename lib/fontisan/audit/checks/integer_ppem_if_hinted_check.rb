# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Hinted fonts (with an fpgm table) must set head.flags bit 3 so
      # PPEM values are rounded to integers in scaler math.
      #
      # Port of Fontspector's `integer_ppem_if_hinted` check.
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/head
      class IntegerPpemIfHintedCheck < Check
        # head.flags bit 3: Force ppem to integer values.
        FLAG_FORCE_INTEGER_PPEM = 0x0008

        def self.call(font)
          return [] unless font.has_table?("fpgm")

          head = font.table("head")
          return [] unless head

          return [] if (head.flags & FLAG_FORCE_INTEGER_PPEM) != 0

          [issue(severity: :error,
                 message: "This is a hinted font, so it must have bit 3 set on " \
                          "the flags of the head table, so that PPEM values will " \
                          "be rounded into an integer value.",
                 location: "head.flags")]
        end

        def self.code
          :integer_ppem_if_hinted
        end
      end
    end
  end
end
