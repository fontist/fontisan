# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # OS/2 fsType must be 0 (Installable Embedding) on Google Fonts.
      #
      # Port of Fontspector's `googlefonts/fstype` check.
      class GooglefontsFstypeCheck < Check
        RESTRICTIONS = [
          [0x0002, "* The font must not be modified, embedded or exchanged in " \
                   "any manner without first obtaining permission of the legal " \
                   "owner."],
          [0x0004, "* The font may be embedded, and temporarily loaded on the " \
                   "remote system, but documents that use it must not be " \
                   "editable."],
          [0x0008, "* The font may be embedded but must only be installed " \
                   "temporarily on other systems."],
          [0x0100, "* The font may not be subsetted prior to embedding."],
          [0x0200, "* Only bitmaps contained in the font may be embedded. No " \
                   "outline data may be embedded."],
        ].freeze
        RESERVED_MASK = 0b1111110011110001

        def self.call(font)
          os2 = font.table("OS/2")
          return [] unless os2

          value = os2.fs_type.to_i
          return [] if value.zero?

          restrictions = RESTRICTIONS.filter_map do |bit, text|
            text if (value & bit) != 0
          end
          if (value & RESERVED_MASK) != 0
            restrictions << "* There are reserved bits set, which indicates " \
                            "an invalid setting."
          end
          [issue(
            severity: :error,
            message: "In this font fsType is set to #{value} meaning that:\n" \
                     "#{restrictions.join("\n")}\n\nNo such DRM restrictions " \
                     "can be enabled on the Google Fonts collection, so the " \
                     "fsType field must be set to zero (Installable Embedding) " \
                     "instead.",
            location: "OS/2.fsType",
          )]
        end

        def self.code
          :"googlefonts/fstype"
        end
      end
    end
  end
end
