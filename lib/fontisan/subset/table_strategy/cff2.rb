# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # CFF2 (Compact Font Format 2) subsetter strategy.
      #
      # Delegates to [Variation::Subsetting::Cff2Table] for glyph filtering
      # (CharStrings INDEX and FDSelect) and variation-preserving axis
      # pruning (VarStore regions and blend operands). Unlike the CFF1
      # subsetter (which routes through UFO), CFF2 uses a standalone binary
      # filter because its charstrings carry blend/vsindex operators that
      # the UFO round-trip would strip.
      class Cff2
        # @param context [SubsetContext]
        # @param tag [String] "CFF2"
        # @param table [Object] parsed CFF2 table (unused — we read raw bytes)
        # @return [String] subset CFF2 table bytes
        def self.call(context:, tag:, table:)
          raw = raw_bytes_from_font(context.font) || raw_bytes_from_table(table)
          if raw.nil? || raw.empty?
            raise Fontisan::SubsettingError, "CFF2: table data is missing or empty"
          end

          order = Variation::Subsetting::GlyphOrder.from_mapping(context.mapping)
          Variation::Subsetting::Cff2Table.new(raw).subset(
            glyph_order: order,
            axis_selection: context.state&.axis_selection,
          )
        rescue Fontisan::SubsettingError
          raise
        rescue StandardError => e
          raise Fontisan::SubsettingError, "CFF2: #{e.message}"
        end

        def self.raw_bytes_from_font(font)
          return nil unless font.respond_to?(:table_data)

          font.table_data("CFF2") || (font.respond_to?(:table) && font.table("CFF2")&.raw_data)
        end
        private_class_method :raw_bytes_from_font

        def self.raw_bytes_from_table(table)
          return table if table.is_a?(String)

          table&.raw_data
        end
        private_class_method :raw_bytes_from_table
      end
    end
  end
end
