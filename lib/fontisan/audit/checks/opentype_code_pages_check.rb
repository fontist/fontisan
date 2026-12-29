# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The OS/2 ulCodePageRange1/2 fields must declare at least one code page.
      #
      # Port of Fontspector's `opentype/code_pages` check.
      class OpentypeCodePagesCheck < Check
        def self.call(font)
          return [] unless font.has_table?("OS/2")

          os2 = font.table("OS/2")
          return [] unless os2

          cpr1 = os2.ul_code_page_range1
          cpr2 = os2.ul_code_page_range2
          return [] unless cpr1.nil? || cpr2.nil? ||
            (cpr1.to_i.zero? && cpr2.to_i.zero?)

          [issue(severity: :error,
                 message: "No code pages defined in the OS/2 table " \
                          "ulCodePageRange1 and CodePageRange2 fields.",
                 location: "OS/2.ulCodePageRange1")]
        end

        def self.code
          :"opentype/code_pages"
        end
      end
    end
  end
end
