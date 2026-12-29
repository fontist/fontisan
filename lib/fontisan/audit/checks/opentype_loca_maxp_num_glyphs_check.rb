# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The number of entries in the loca table (minus the final end offset)
      # must equal numGlyphs in the maxp table.
      #
      # Port of Fontspector's `opentype/loca/maxp_num_glyphs` check.
      class OpentypeLocaMaxpNumGlyphsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("loca")

          head = font.table("head")
          maxp = font.table("maxp")
          return [] unless head && maxp

          data = font.table_data("loca") || "".b
          entry_size = head.index_to_loc_format.to_i.zero? ? 2 : 4
          entries = data.bytesize / entry_size
          loca_len = [entries - 1, 0].max
          return [] if loca_len == maxp.num_glyphs.to_i

          [issue(severity: :error,
                 message: "Corrupt \"loca\" table or wrong numGlyphs in " \
                          "\"maxp\" table.",
                 location: "loca")]
        end

        def self.code
          :"opentype/loca/maxp_num_glyphs"
        end
      end
    end
  end
end
