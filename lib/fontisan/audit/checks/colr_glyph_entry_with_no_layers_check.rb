# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # A COLR base glyph record with zero layers triggers a Windows 10
      # rendering bug.
      #
      # Port of Fontspector's `colr_glyph_entry_with_no_layers` check.
      class ColrGlyphEntryWithNoLayersCheck < Check
        def self.call(font)
          return [] unless font.has_table?("COLR")

          colr = font.table("COLR")
          return [] unless colr

          records = colr.respond_to?(:base_glyph_records) ? colr.base_glyph_records : []
          bad = Array(records).select { |rec| rec.num_layers.to_i.zero? }
          return [] if bad.empty?

          names = bad.map { |rec| rec.glyph_id.to_s }
          [issue(severity: :error,
                 message: "This font has colr glyphs with no layers: " \
                          "#{names.inspect}",
                 location: "COLR.baseGlyphRecords")]
        end

        def self.code
          :colr_glyph_entry_with_no_layers
        end
      end
    end
  end
end
