# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Vertical-metric line gaps should be zero: both hhea.lineGap and
      # OS/2.sTypoLineGap add leading that platforms apply differently
      # (some above the line, some shared, some ignored), so consistent
      # linespacing across platforms needs both at 0.
      #
      # Port of Fontspector's `linegaps` check.
      #
      # @see https://googlefonts.github.io/gf-guide/metrics.html
      class LinegapsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("OS/2") && font.has_table?("hhea")

          os2 = font.table("OS/2")
          hhea = font.table("hhea")
          issues = []
          if hhea.line_gap != 0
            issues << issue(severity: :warning,
                            message: "hhea lineGap is not equal to 0 (is #{hhea.line_gap})",
                            location: "hhea.lineGap")
          end
          if os2.s_typo_line_gap != 0
            issues << issue(severity: :warning,
                            message: "OS/2 sTypoLineGap is not equal to 0 " \
                                     "(is #{os2.s_typo_line_gap})",
                            location: "OS/2.sTypoLineGap")
          end
          issues
        end

        def self.code
          :linegaps
        end
      end
    end
  end
end
