# frozen_string_literal: true

require "stringio"

module Fontisan
  module Tables
    class Cff
      # FDSelect mapping for CID-keyed CFF fonts: one Font DICT index per
      # glyph.
      #
      # Formats:
      # - 0: one byte per glyph
      # - 3: ranges with 16-bit first/sentinel and an 8-bit FD index
      # - 4: ranges with 32-bit first/sentinel and a 16-bit FD index
      #
      # Reference: Adobe Technical Note #5176, section 19.
      class FdSelect
        # Read the FDSelect subtable at +offset+ and return one FD index per
        # glyph.
        #
        # @param raw_data [String] CFF table bytes
        # @param offset [Integer] FDSelect offset within the CFF table
        # @param num_glyphs [Integer] Number of glyphs
        # @return [Array<Integer>] FD index per glyph
        def self.read(raw_data, offset, num_glyphs)
          io = StringIO.new(raw_data)
          io.set_encoding(::Encoding::BINARY)
          io.seek(offset)
          format = read_byte(io)

          case format
          when 0 then format0(io, num_glyphs)
          when 3 then format3(io, num_glyphs)
          when 4 then format4(io, num_glyphs)
          else
            raise CorruptedTableError, "Invalid FDSelect format: #{format}"
          end
        end

        # Format 0: one FD index byte per glyph.
        def self.format0(io, num_glyphs)
          bytes = io.read(num_glyphs)
          if bytes.nil? || bytes.bytesize < num_glyphs
            raise CorruptedTableError, "Unexpected end of FDSelect"
          end

          bytes.unpack("C*")
        end
        private_class_method :format0

        # Format 3: uint16 numRanges, Range3[], uint16 sentinel.
        def self.format3(io, num_glyphs)
          count = read_u16(io)
          ranges = Array.new(count) do
            [read_u16(io), read_byte(io)]
          end
          sentinel = read_u16(io)
          assignments(num_glyphs, ranges, sentinel)
        end
        private_class_method :format3

        # Format 4: uint32 numRanges, Range4[], uint32 sentinel.
        def self.format4(io, num_glyphs)
          count = read_u32(io)
          ranges = Array.new(count) do
            [read_u32(io), read_u16(io)]
          end
          sentinel = read_u32(io)
          assignments(num_glyphs, ranges, sentinel)
        end
        private_class_method :format4

        # Expand range records into one FD index per glyph.
        def self.assignments(num_glyphs, ranges, sentinel)
          result = Array.new(num_glyphs, 0)
          ranges.each_with_index do |(first, fd), index|
            limit = index + 1 < ranges.length ? ranges[index + 1][0] : sentinel
            next if first >= num_glyphs

            stop = [limit, num_glyphs].min
            next if stop <= first

            result.fill(fd, first, stop - first)
          end
          result
        end
        private_class_method :assignments

        def self.read_byte(io)
          byte = io.getbyte
          raise CorruptedTableError, "Unexpected end of FDSelect" if byte.nil?

          byte
        end
        private_class_method :read_byte

        def self.read_u16(io)
          bytes = io.read(2)
          if bytes.nil? || bytes.bytesize < 2
            raise CorruptedTableError, "Unexpected end of FDSelect"
          end

          bytes.unpack1("n")
        end
        private_class_method :read_u16

        def self.read_u32(io)
          bytes = io.read(4)
          if bytes.nil? || bytes.bytesize < 4
            raise CorruptedTableError, "Unexpected end of FDSelect"
          end

          bytes.unpack1("N")
        end
        private_class_method :read_u32
      end
    end
  end
end
