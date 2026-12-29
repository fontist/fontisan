# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2 achVendID should be a registered vendor ID.
      #
      # Port of Fontspector's `googlefonts/vendor_id` check.
      class GooglefontsVendorIdCheck < Check
        BAD_VIDS = ["UKWN", "ukwn", "PfEd", "PYRS"].freeze
        SUGGEST_MICROSOFT_VENDORLIST_WEBSITE =
          "If you registered it recently, then it's safe to ignore this " \
          "warning message. Otherwise, you should set it to your own unique " \
          "4 character code, and register it with Microsoft at " \
          "https://www.microsoft.com/typography/links/vendorlist.aspx\n"

        def self.call(font)
          os2 = font.table("OS/2")
          vendor_id = tag_string(os2.ach_vend_id)
          if vendor_id.empty?
            [issue(
              severity: :warning,
              message: "OS/2 VendorID is not set.\n" \
                       "#{SUGGEST_MICROSOFT_VENDORLIST_WEBSITE}",
              location: "OS/2.achVendID",
            )]
          elsif BAD_VIDS.include?(vendor_id)
            [issue(
              severity: :warning,
              message: "OS/2 VendorID is '#{vendor_id}', a font editor " \
                       "default.\n#{SUGGEST_MICROSOFT_VENDORLIST_WEBSITE}",
              location: "OS/2.achVendID",
            )]
          elsif !GooglefontsData::VENDOR_IDS.include?(vendor_id)
            [issue(
              severity: :warning,
              message: "OS/2 VendorID value '#{vendor_id}' is not yet " \
                       "recognized.\n#{SUGGEST_MICROSOFT_VENDORLIST_WEBSITE}",
              location: "OS/2.achVendID",
            )]
          else
            []
          end
        end

        # `ach_vend_id` as a 4-character tag: printable ASCII as-is, anything
        # else as {0xNN} (skrifa's Tag Display).
        def self.tag_string(raw)
          raw.to_s.bytes.map do |byte|
            (0x20..0x7E).cover?(byte) ? byte.chr : format("{0x%02X}", byte)
          end.join
        end
        private_class_method :tag_string

        def self.code
          :"googlefonts/vendor_id"
        end
      end
    end
  end
end
