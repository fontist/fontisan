# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Reader and writer for the DeltaSetIndexMap structure (OpenType
      # Variation Common Table Formats).
      #
      # Layout:
      #   uint8 format (0 or 1)
      #   uint8 entryFormat
      #   uint16 mapCount (format 0) / uint32 mapCount (format 1)
      #   MapEntry mapData[mapCount]
      #
      # entryFormat:
      #   bits 0-3: inner index bit count minus 1
      #   bits 4-5: map entry size in bytes minus 1
      #   bits 6-7: reserved
      #
      # Each entry encodes the inner index in the low bits and the outer
      # index in the remaining high bits. Glyph IDs at or beyond mapCount
      # map to the last entry.
      class DeltaSetIndexMap
        MAX_INNER_BITS = 16
        MAX_ENTRY_BYTES = 4

        # @return [Integer] format (0 or 1)
        attr_reader :format

        # @return [Integer] entryFormat byte
        attr_reader :entry_format

        # @return [Integer] number of entries
        attr_reader :map_count

        # @return [Array<Array<Integer>>] [outer_index, inner_index] pairs
        attr_reader :entries

        # Parse a DeltaSetIndexMap from +data+ at +offset+.
        #
        # @param data [String] binary table bytes
        # @param offset [Integer] offset of the map within +data+
        # @return [DeltaSetIndexMap]
        def self.read(data, offset = 0)
          bytes = data.to_s.b
          if offset.negative? || offset + 4 > bytes.bytesize
            raise CorruptedVariationDataError.new(
              table: "DeltaSetIndexMap", details: "map header truncated",
            )
          end

          format = bytes.getbyte(offset)
          entry_format = bytes.getbyte(offset + 1)
          count_size = format.zero? ? 2 : 4
          if offset + 2 + count_size > bytes.bytesize
            raise CorruptedVariationDataError.new(
              table: "DeltaSetIndexMap", details: "map count truncated",
            )
          end

          map_count = if count_size == 2
                        bytes.byteslice(offset + 2, 2).unpack1("n")
                      else
                        bytes.byteslice(offset + 2, 4).unpack1("N")
                      end
          entry_size = ((entry_format & 0x30) >> 4) + 1
          inner_bits = (entry_format & 0x0F) + 1
          data_offset = offset + 2 + count_size
          if data_offset + (map_count * entry_size) > bytes.bytesize
            raise CorruptedVariationDataError.new(
              table: "DeltaSetIndexMap", details: "map entries truncated",
            )
          end

          entries = Array.new(map_count) do |i|
            raw = bytes.byteslice(data_offset + (i * entry_size), entry_size)
            value = raw.bytes.inject(0) { |acc, byte| (acc << 8) | byte }
            [value >> inner_bits, value & ((1 << inner_bits) - 1)]
          end
          new(format, entry_format, map_count, entries)
        end

        # Build a DeltaSetIndexMap with the most compact entry encoding.
        #
        # @param entries [Array<Array<Integer>>] [outer, inner] pairs
        # @return [String] binary map bytes
        def self.build(entries)
          pairs = entries.map { |outer, inner| [outer.to_i, inner.to_i] }
          max_inner = pairs.map(&:last).max || 0
          max_outer = pairs.map(&:first).max || 0
          if max_inner.negative? || max_inner >= (1 << MAX_INNER_BITS) ||
              max_outer.negative?
            raise SubsettingError,
                  "DeltaSetIndexMap index out of range (outer #{max_outer}, inner #{max_inner})"
          end

          inner_bits = [max_inner.bit_length, 1].max
          outer_bits = max_outer.bit_length
          total_bits = inner_bits + outer_bits
          entry_size = [(total_bits + 7) / 8, 1].max
          if entry_size > MAX_ENTRY_BYTES
            raise SubsettingError,
                  "DeltaSetIndexMap entry needs #{entry_size} bytes"
          end

          entry_format = ((entry_size - 1) << 4) | (inner_bits - 1)
          format = pairs.length <= 0xFFFF ? 0 : 1
          io = +"".b
          io << [format, entry_format].pack("CC")
          io << (format.zero? ? [pairs.length].pack("n") : [pairs.length].pack("N"))
          inner_mask = (1 << inner_bits) - 1
          pairs.each do |outer, inner|
            value = (outer << inner_bits) | (inner & inner_mask)
            bytes = []
            entry_size.times do
              bytes.unshift(value & 0xFF)
              value >>= 8
            end
            io << bytes.pack("C*")
          end
          io
        end

        # @param format [Integer]
        # @param entry_format [Integer]
        # @param map_count [Integer]
        # @param entries [Array<Array<Integer>>]
        def initialize(format, entry_format, map_count, entries)
          @format = format
          @entry_format = entry_format
          @map_count = map_count
          @entries = entries.freeze
          @inner_bits = (entry_format & 0x0F) + 1
        end

        # Look up the delta-set index for a glyph ID. Out-of-range glyph
        # IDs clamp to the last entry per the OpenType specification.
        #
        # @param glyph_id [Integer]
        # @return [Array<Integer>] [outer_index, inner_index]
        def lookup(glyph_id)
          return [0, 0] if @entries.empty?

          index = glyph_id.negative? ? 0 : [glyph_id, @entries.length - 1].min
          @entries[index]
        end

        # Project the map onto a glyph order.
        #
        # @param glyph_order [GlyphOrder]
        # @return [Array<Array<Integer>>] entries for each new GID; holes
        #   (nil old GID) map to [0, 0]
        def project(glyph_order)
          glyph_order.old_gids.map do |old_gid|
            old_gid.nil? ? [0, 0] : lookup(old_gid)
          end
        end

        # @return [Array<Array<Integer>>] alias kept for readability
        def to_a
          @entries
        end
      end
    end
  end
end
