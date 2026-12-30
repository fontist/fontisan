# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2.fsSelection Bold/Italic/Regular flags must match the font style
      # and the bold/italic bits in head.macStyle.
      #
      # Port of Fontspector's `opentype/fsselection` check.
      class OpentypeFsselectionCheck < Check
        BOLD = 0x0020
        ITALIC = 0x0001
        REGULAR = 0x0040
        MAC_BOLD = 0x0001
        MAC_ITALIC = 0x0002

        def self.call(font)
          os2 = font.has_table?("OS/2") ? font.table("OS/2") : nil
          head = font.has_table?("head") ? font.table("head") : nil
          return [] unless os2 && head

          style = FontStyle.style(font)
          return [] if style.nil?

          flags = os2.fs_selection.to_i
          bold_seen = (flags & BOLD) != 0
          italic_seen = (flags & ITALIC) != 0
          regular_seen = (flags & REGULAR) != 0
          bold_expected = ["Bold", "BoldItalic"].include?(style)
          italic_expected = style.include?("Italic")
          regular_expected = !bold_expected && !italic_expected
          issues = []
          [[bold_seen, bold_expected, "Bold"],
           [italic_seen, italic_expected, "Italic"],
           [regular_seen, regular_expected, "Regular"]].each do |seen, expected, label|
            next if seen == expected

            issues << issue(
              severity: :error,
              message: "fsSelection #{label} flag #{seen} does not match " \
                       "font style #{style}",
              location: "OS/2.fsSelection",
            )
          end

          mac = head.mac_style.to_i
          mac_bold = (mac & MAC_BOLD) != 0
          mac_italic = (mac & MAC_ITALIC) != 0
          [[bold_seen, mac_bold, "Bold"],
           [italic_seen, mac_italic, "Italic"]].each do |seen, mac_flag, label|
            next if seen == mac_flag

            issues << issue(
              severity: :error,
              message: "fsSelection #{label} flag #{seen} does not match " \
                       "macStyle #{mac_flag} flag",
              location: "OS/2.fsSelection",
            )
          end
          issues
        end

        def self.code
          :"opentype/fsselection"
        end
      end
    end
  end
end
