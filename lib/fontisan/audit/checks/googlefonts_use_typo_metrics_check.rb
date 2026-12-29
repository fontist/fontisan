# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2 fsSelection bit 7 (USE_TYPO_METRICS) must be set (except CJK).
      #
      # Port of Fontspector's `googlefonts/use_typo_metrics` check.
      class GooglefontsUseTypoMetricsCheck < Check
        USE_TYPO_METRICS = 0x0080
        CJK_RANGES = [
          0x1100..0x11FF, 0x3040..0x309F, 0x30A0..0x30FF, 0x31F0..0x31FF,
          0x3100..0x312F, 0x31A0..0x31BF, 0x3130..0x318F, 0x3200..0x32FF,
          0x3300..0x33FF, 0xAC00..0xD7AF, 0x4E00..0x9FFF, 0x2E80..0x2EFF,
          0x2F00..0x2FDF, 0x2FF0..0x2FFF, 0x3400..0x4DBF, 0x20000..0x2A6DF,
          0x3190..0x319F, 0x31C0..0x31EF, 0xF900..0xFAFF, 0x2F800..0x2FA1F
        ].freeze

        def self.call(font)
          return [] if cjk_font?(font)

          os2 = font.table("OS/2")
          unless os2 && (os2.fs_selection.to_i & USE_TYPO_METRICS) != 0
            return [issue(
              severity: :error,
              message: "OS/2.fsSelection bit 7 (USE_TYPO_METRICS) was NOT set.",
              location: "OS/2.fsSelection",
            )]
          end
          []
        end

        def self.cjk_font?(font)
          cmap = font.table("cmap")
          return false unless cmap

          count = cmap.unicode_mappings.keys.count do |cp|
            CJK_RANGES.any? { |range| range.cover?(cp) }
          end
          count > 150
        end
        private_class_method :cjk_font?

        def self.code
          :"googlefonts/use_typo_metrics"
        end
      end
    end
  end
end
