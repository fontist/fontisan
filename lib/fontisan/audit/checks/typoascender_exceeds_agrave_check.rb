# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # macOS uses OS/2.sTypoAscender for line height; when it is smaller
      # than the Agrave's yMax the font's value is ignored. Warn when
      # sTypoAscender does not exceed /Agrave's yMax.
      #
      # Port of Fontspector's `typoascender_exceeds_Agrave` check.
      class TypoascenderExceedsAgraveCheck < Check
        AGRAVE = 0x00C0

        def self.call(font)
          os2 = font.table("OS/2")
          cmap = font.table("cmap")
          return [] unless os2 && cmap

          return [] unless cmap.unicode_mappings.key?(AGRAVE)

          outline = GlyphAccessor.new(font).outline_for_codepoint(AGRAVE)
          return [] unless outline

          y_max = outline.bbox[:y_max].to_f
          typo_ascender = os2.s_typo_ascender.to_f
          return [] if typo_ascender >= y_max

          [issue(severity: :warning,
                 message: "OS/2.sTypoAscender value should be greater than " \
                          "#{format_number(y_max)}, but got " \
                          "#{os2.s_typo_ascender} instead",
                 location: "OS/2.sTypoAscender")]
        rescue StandardError
          []
        end

        def self.format_number(value)
          value == value.to_i ? value.to_i.to_s : value.to_s
        end
        private_class_method :format_number

        def self.code
          :typoascender_exceeds_Agrave
        end
      end
    end
  end
end
