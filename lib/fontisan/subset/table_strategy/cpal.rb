# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # CPAL strategy: CPAL is not glyph-indexed (COLR layer records keep
      # their palette indices unchanged), so the table is preserved
      # verbatim after being re-parsed and structurally validated.
      class Cpal
        TAG = "CPAL"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          validate(data, num_glyphs: nil, tag: TAG)
          data.dup
        end

        def self.validate(data, num_glyphs: nil, tag: TAG)
          _ = num_glyphs
          cpal = begin
            Tables::Cpal.read(data)
          rescue StandardError => e
            RawBytes.fail!(tag, "failed to parse: #{e.message}")
          end
          RawBytes.fail!(tag, "invalid CPAL header") unless cpal.valid?

          entries = cpal.num_palette_entries
          palettes = cpal.num_palettes
          records = cpal.num_color_records
          unless cpal.color_records_array_offset + (records * 4) <= data.bytesize
            RawBytes.fail!(tag, "color records run past table")
          end
          if cpal.palette_indices.size != palettes
            RawBytes.fail!(tag, "palette indices count mismatch")
          end

          cpal.palette_indices.each_with_index do |start, index|
            if start + entries > records
              RawBytes.fail!(tag, "palette #{index} runs past color records")
            end
          end
          unless cpal.color_records.size == records
            RawBytes.fail!(tag, "color records count mismatch")
          end
        end
      end
    end
  end
end
