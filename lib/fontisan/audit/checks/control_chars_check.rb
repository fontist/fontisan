# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Unacceptable control characters (U+0001–U+001F, except U+000D CR)
      # mapped in the cmap can cause rendering issues on some platforms.
      #
      # Port of Fontspector's `control_chars` check.
      class ControlCharsCheck < Check
        def self.call(font)
          cmap = font.table("cmap")
          return [] unless cmap

          mappings = cmap.unicode_mappings
          ((0x01..0x1F).to_a - [0x0D]).filter_map do |cp|
            next unless mappings.key?(cp)

            issue(severity: :error,
                  message: "Unacceptable control character U+#{format('%04X', cp)} " \
                           "found in font",
                  location: "cmap.U+#{format('%04X', cp)}")
          end
        end

        def self.code
          :control_chars
        end
      end
    end
  end
end
