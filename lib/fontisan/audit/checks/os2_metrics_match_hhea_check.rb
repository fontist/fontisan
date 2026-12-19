# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2 and hhea vertical metrics should match so macOS (hhea) and
      # Windows (OS/2) compute the same linespacing. CJK fonts are skipped
      # (as in Fontspector): more than 150 mapped CJK codepoints marks a
      # CJK font.
      #
      # Port of Fontspector's `os2_metrics_match_hhea` check.
      class Os2MetricsMatchHheaCheck < Check
        # Fontspector's is_cjk codepoint ranges (CJK_UNICODE_RANGES).
        CJK_RANGES = [
          0x1100..0x11FF, 0x3040..0x309F, 0x30A0..0x30FF, 0x31F0..0x31FF,
          0x3100..0x312F, 0x31A0..0x31BF, 0x3130..0x318F, 0x3200..0x32FF,
          0x3300..0x33FF, 0xAC00..0xD7AF, 0x4E00..0x9FFF, 0x2E80..0x2EFF,
          0x2F00..0x2FDF, 0x2FF0..0x2FFF, 0x3400..0x4DBF, 0x20000..0x2A6DF,
          0x3190..0x319F, 0x31C0..0x31EF, 0xF900..0xFAFF, 0x2F800..0x2FA1F
        ].freeze
        CJK_THRESHOLD = 150

        def self.call(font)
          return [] unless font.has_table?("OS/2") && font.has_table?("hhea")
          return [] if cjk_font?(font)

          os2 = font.table("OS/2")
          hhea = font.table("hhea")
          issues = []
          if os2.s_typo_ascender != hhea.ascent
            issues << issue(severity: :error,
                            message: "OS/2 sTypoAscender (#{os2.s_typo_ascender}) " \
                                     "and hhea ascent (#{hhea.ascent}) must be equal.",
                            location: "OS/2.sTypoAscender")
          end
          if os2.s_typo_descender != hhea.descent
            issues << issue(severity: :error,
                            message: "OS/2 sTypoDescender (#{os2.s_typo_descender}) " \
                                     "and hhea descent (#{hhea.descent}) must be equal.",
                            location: "OS/2.sTypoDescender")
          end
          if os2.s_typo_line_gap != hhea.line_gap
            issues << issue(severity: :error,
                            message: "OS/2 sTypoLineGap (#{os2.s_typo_line_gap}) " \
                                     "and hhea lineGap (#{hhea.line_gap}) must be equal.",
                            location: "OS/2.sTypoLineGap")
          end
          issues
        end

        def self.cjk_font?(font)
          cmap = font.table("cmap")
          return false unless cmap

          mappings = cmap.unicode_mappings
          count = mappings.count { |cp, _| cjk_codepoint?(cp) }
          count > CJK_THRESHOLD
        rescue StandardError
          false
        end
        private_class_method :cjk_font?

        def self.cjk_codepoint?(cp)
          CJK_RANGES.any? { |range| range.cover?(cp) }
        end
        private_class_method :cjk_codepoint?

        def self.code
          :os2_metrics_match_hhea
        end
      end
    end
  end
end
