# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Informative comparison of hinted and dehinted font sizes.
      #
      # Port of Fontspector's `hinting_impact` check. The font is hinted when
      # it carries an `fpgm`, `prep` or `cvt ` table. Sizes are measured from
      # the sfnt table payloads (12-byte offset table + 16-byte directory
      # entries + table bytes); dehinting removes those three tables and, when
      # the first 100 non-empty glyphs include a simple glyph with
      # instructions, the simple-glyph instruction bytes. CFF/CFF2 hinting is
      # not stripped.
      class HintingImpactCheck < Check
        HINT_TABLES = ["fpgm", "prep", "cvt "].freeze
        INSTRUCTION_SCAN_LIMIT = 100

        def self.call(font)
          return [] unless hinted?(font)

          hinted_size = sfnt_size(font)
          removed = HINT_TABLES.sum do |tag|
            next 0 unless font.has_table?(tag)

            16 + (Wave21Support.table_data(font, tag)&.bytesize || 0)
          end
          removed += removed_glyf_instructions(font)
          dehinted_size = [hinted_size - removed, 0].max
          increase = hinted_size - dehinted_size
          change = if dehinted_size.zero?
                     "inf"
                   else
                     Wave21Support.format_1(
                       ((hinted_size.to_f / dehinted_size) - 1.0) * 100.0,
                     )
                   end
          message = "Hinting filesize impact:\n\n " \
                    "|               | Font file     |\n " \
                    "|:------------- | ---------------:|\n " \
                    "| Dehinted Size | #{dehinted_size} |\n " \
                    "| Hinted Size   | #{hinted_size}   |\n " \
                    "| Increase      | #{increase}      |\n " \
                    "| Change        | #{change} %  |"
          [issue(severity: :info, message: message, location: "glyf")]
        end

        def self.hinted?(font)
          HINT_TABLES.any? { |tag| font.has_table?(tag) }
        end

        def self.sfnt_size(font)
          tags = []
          seen = {}
          Array(font.table_names).each do |tag|
            next if seen[tag]

            seen[tag] = true
            tags << tag
          end
          payload = tags.sum do |tag|
            Wave21Support.table_data(font, tag)&.bytesize || 0
          end
          12 + (16 * tags.length) + payload
        end

        def self.removed_glyf_instructions(font)
          slices = Wave21Support.glyf_slices(font)
          return 0 unless slices

          infos = slices.filter_map do |slice|
            slice && Wave21Support.outline_info(slice)
          end
          hinted = infos.first(INSTRUCTION_SCAN_LIMIT).any? do |info|
            info[:simple] && info[:instructions].positive?
          end
          return 0 unless hinted

          infos.sum { |info| info[:simple] ? info[:instructions] : 0 }
        end

        def self.code
          :hinting_impact
        end
      end
    end
  end
end
