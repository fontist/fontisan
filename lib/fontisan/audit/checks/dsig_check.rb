# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The DSIG table is only required by old programs (e.g. MS Office
      # 2013); the current recommendation is to remove it.
      #
      # Port of Fontspector's `dsig` check.
      class DsigCheck < Check
        def self.call(font)
          return [] unless font.has_table?("DSIG")

          [issue(severity: :warning,
                 message: "This font has a digital signature (DSIG table) which " \
                          "is only required on old programs like MS Office 2013 " \
                          "in order to work properly. The current recommendation " \
                          "is to completely remove the DSIG table.",
                 location: "tables.DSIG")]
        end

        def self.code
          :dsig
        end
      end
    end
  end
end
