# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # A font claiming CJK coverage (OS/2 code-page / Unicode range bits)
      # should map at least 150 CJK codepoints (Kana's size, the smallest
      # CJK writing system).
      #
      # Port of Fontspector's `cjk_not_enough_glyphs` check.
      class CjkNotEnoughGlyphsCheck < Check
        # Fontspector's is_cjk codepoint ranges (CJK_UNICODE_RANGES).
        CJK_RANGES = [
          0x1100..0x11FF, 0x3040..0x309F, 0x30A0..0x30FF, 0x31F0..0x31FF,
          0x3100..0x312F, 0x31A0..0x31BF, 0x3130..0x318F, 0x3200..0x32FF,
          0x3300..0x33FF, 0xAC00..0xD7AF, 0x4E00..0x9FFF, 0x2E80..0x2EFF,
          0x2F00..0x2FDF, 0x2FF0..0x2FFF, 0x3400..0x4DBF, 0x20000..0x2A6DF,
          0x3190..0x319F, 0x31C0..0x31EF, 0xF900..0xFAFF, 0x2F800..0x2FA1F
        ].freeze
        CJK_THRESHOLD = 150
        CJK_CODEPAGE_BITS = [17, 18, 19, 20, 21].freeze
        CJK_UNICODE_RANGE1_BITS = [28].freeze
        CJK_UNICODE_RANGE2_BITS = [17, 18, 19, 20, 22, 23, 24, 27, 29].freeze

        def self.call(font)
          return [] unless claiming_cjk?(font)

          glyphs = cjk_codepoints(font)
          count = glyphs.size
          return [] unless count.positive? && count < CJK_THRESHOLD

          [issue(severity: :warning,
                 message: message(count, glyphs),
                 location: "cmap")]
        end

        def self.message(count, glyphs)
          noun = count == 1 ? "There is only one CJK glyph" : "There are only #{count} CJK glyphs"
          list = glyphs.map { |cp| format("U+%04X", cp) }.join("\n")
          "#{noun} when there needs to be at least #{CJK_THRESHOLD} in order to " \
            "support the smallest CJK writing system, Kana.\n" \
            "The following CJK glyphs were found:\n\n#{list}\n" \
            "Please check that these glyphs have the correct unicodes."
        end
        private_class_method :message

        def self.claiming_cjk?(font)
          os2 = font.has_table?("OS/2") ? font.table("OS/2") : nil
          return false unless os2

          codepages = os2.ul_code_page_range1.to_i
          return true if CJK_CODEPAGE_BITS.any? { |bit| (codepages & (1 << bit)) != 0 }

          range1 = os2.ul_unicode_range1.to_i
          return true if CJK_UNICODE_RANGE1_BITS.any? { |bit| (range1 & (1 << bit)) != 0 }

          range2 = os2.ul_unicode_range2.to_i
          CJK_UNICODE_RANGE2_BITS.any? { |bit| (range2 & (1 << bit)) != 0 }
        end
        private_class_method :claiming_cjk?

        def self.cjk_codepoints(font)
          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          return [] unless cmap

          cmap.unicode_mappings.keys.select do |cp|
            CJK_RANGES.any? { |range| range.cover?(cp) }
          end.sort
        end
        private_class_method :cjk_codepoints

        def self.code
          :cjk_not_enough_glyphs
        end
      end
    end
  end
end
