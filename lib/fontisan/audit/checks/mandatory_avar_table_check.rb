# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Variable fonts should include an avar table unless their axis
      # progression rates are linear.
      #
      # Port of Fontspector's `mandatory_avar_table` check.
      class MandatoryAvarTableCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")
          return [] if font.has_table?("avar")

          [issue(severity: :warning,
                 message: "The font does not include an avar table. If the " \
                          "progression rates of axes is linear and no user-mapping " \
                          "is expected, this is fine, and this check can be " \
                          "ignored or excluded.",
                 location: "avar")]
        end

        def self.code
          :mandatory_avar_table
        end
      end
    end
  end
end
