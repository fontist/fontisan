# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # CJK fonts should carry the `chws` and `vchw` contextual halving
      # features recommended by the W3C for spacing CJK glyphs under JLREQ.
      # Only runs on CJK fonts (more than 150 mapped CJK codepoints).
      #
      # Port of Fontspector's `cjk_chws_feature` check.
      class CjkChwsFeatureCheck < Check
        # Fontspector's is_cjk codepoint ranges (CJK_UNICODE_RANGES).
        CJK_RANGES = [
          0x1100..0x11FF, 0x3040..0x309F, 0x30A0..0x30FF, 0x31F0..0x31FF,
          0x3100..0x312F, 0x31A0..0x31BF, 0x3130..0x318F, 0x3200..0x32FF,
          0x3300..0x33FF, 0xAC00..0xD7AF, 0x4E00..0x9FFF, 0x2E80..0x2EFF,
          0x2F00..0x2FDF, 0x2FF0..0x2FFF, 0x3400..0x4DBF, 0x20000..0x2A6DF,
          0x3190..0x319F, 0x31C0..0x31EF, 0xF900..0xFAFF, 0x2F800..0x2FA1F
        ].freeze
        CJK_THRESHOLD = 150
        REQUIRED_FEATURES = %w[chws vchw].freeze
        HINT = "Use chws_tool (https://github.com/googlefonts/chws_tool) " \
               "to add it."

        def self.call(font)
          return [] unless cjk_font?(font)

          tags = feature_tags(font)
          REQUIRED_FEATURES.filter_map do |feature|
            next if tags.include?(feature)

            issue(severity: :warning,
                  message: "#{feature} feature not found in font. #{HINT}",
                  location: "GSUB.features.#{feature}")
          end
        end

        def self.feature_tags(font)
          %w[GSUB GPOS].flat_map do |tag|
            table = font.has_table?(tag) ? font.table(tag) : nil
            table ? Tables::LayoutCommon.feature_tags(table) : []
          end
        end
        private_class_method :feature_tags

        def self.cjk_font?(font)
          cmap = font.table("cmap")
          return false unless cmap

          mappings = cmap.unicode_mappings
          count = mappings.count { |cp, _| cjk_codepoint?(cp) }
          count > CJK_THRESHOLD
        end
        private_class_method :cjk_font?

        def self.cjk_codepoint?(cp)
          CJK_RANGES.any? { |range| range.cover?(cp) }
        end
        private_class_method :cjk_codepoint?

        def self.code
          :cjk_chws_feature
        end
      end
    end
  end
end
