# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # head.macStyle bold and italic flags must match the font's style.
      #
      # Port of Fontspector's `opentype/mac_style` check.
      class OpentypeMacStyleCheck < Check
        MAC_BOLD = 0x0001
        MAC_ITALIC = 0x0002

        def self.call(font)
          head = font.has_table?("head") ? font.table("head") : nil
          return [] unless head

          style = FontStyle.style(font)
          return [] if style.nil?

          bold = ["Bold", "BoldItalic"].include?(style)
          italic = style.include?("Italic")
          bits = head.mac_style.to_i
          bold_flag = (bits & MAC_BOLD) != 0
          italic_flag = (bits & MAC_ITALIC) != 0
          issues = []
          unless bold_flag == bold
            issues << issue(
              severity: :error,
              message: "macStyle bold flag #{bold_flag} does not match font " \
                       "style #{style}",
              location: "head.macStyle",
            )
          end
          unless italic_flag == italic
            issues << issue(
              severity: :error,
              message: "macStyle italic flag #{italic_flag} does not match " \
                       "font style #{italic}",
              location: "head.macStyle",
            )
          end
          issues
        end

        def self.code
          :"opentype/mac_style"
        end
      end
    end
  end
end
