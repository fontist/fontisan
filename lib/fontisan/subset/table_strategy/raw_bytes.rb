# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # Shared binary parsing/encoding helpers for strategies that work on
      # raw table bytes. Every out-of-bounds read or unsupported construct
      # raises {Fontisan::SubsettingError} with the table tag in the message
      # so malformed inputs fail closed instead of producing corrupt output.
      module RawBytes
        # One DICT entry: operands in stack order, the operator byte(s), and
        # the original encoded bytes (so untouched entries round-trip
        # verbatim, including real numbers and unknown operators).
        DictEntry = Struct.new(:operator, :operands, :raw)

        module_function

        def fail!(tag, message)
          raise Fontisan::SubsettingError, "#{tag}: #{message}"
        end

        # Resolve the raw bytes of +tag+ from the context font, falling back
        # to a String table argument when a caller invokes a strategy
        # directly.
        def fetch(context, tag, table)
          data = table.is_a?(String) ? table : context.font.table_data[tag]
          fail!(tag, "table data is missing or empty") if data.nil? || data.empty?

          data.b
        end

        def u8(data, off, tag)
          fail!(tag, "truncated at offset #{off}") if off.negative? || off >= data.bytesize

          data.getbyte(off)
        end

        def u16(data, off, tag)
          if off.negative? || off + 2 > data.bytesize
            fail!(tag, "truncated reading uint16 at offset #{off}")
          end

          data.byteslice(off, 2).unpack1("n")
        end

        def i16(data, off, tag)
          v = u16(data, off, tag)
          v >= 0x8000 ? v - 0x10000 : v
        end

        def u32(data, off, tag)
          if off.negative? || off + 4 > data.bytesize
            fail!(tag, "truncated reading uint32 at offset #{off}")
          end

          data.byteslice(off, 4).unpack1("N")
        end

        def p16(out, value, tag)
          unless value.is_a?(Integer) && value >= 0 && value <= 0xFFFF
            fail!(tag, "uint16 out of range: #{value.inspect}")
          end

          out << [value].pack("n")
        end

        def p32(out, value, tag)
          unless value.is_a?(Integer) && value >= 0 && value <= 0xFFFFFFFF
            fail!(tag, "uint32 out of range: #{value.inspect}")
          end

          out << [value].pack("N")
        end

        def byteslice(data, off, len, tag)
          if off.negative? || len.negative? || off + len > data.bytesize
            fail!(tag, "range [#{off}, #{off + len}) outside table size #{data.bytesize}")
          end

          data.byteslice(off, len)
        end

        # numGlyphs from the font's maxp table, without requiring a parsed
        # maxp object.
        def num_glyphs(font)
          maxp = font.table("maxp")
          return maxp.num_glyphs if maxp.respond_to?(:num_glyphs) && maxp.num_glyphs

          raw = font.table_data["maxp"]
          fail!("maxp", "table data is missing") if raw.nil? || raw.bytesize < 6

          raw.byteslice(4, 2).unpack1("n")
        end

        # Parse a CFF DICT into ordered entries, preserving the original        # encoded bytes of every entry. CFF1 operators are 0..21 (12 is the
        # escape prefix); CFF2 adds 22..27.
        def dict_entries(data, tag, cff2: false)
          entries = []
          stack = []
          entry_start = 0
          pos = 0
          operator_max = cff2 ? 27 : 21

          while pos < data.bytesize
            byte = data.getbyte(pos)
            if byte <= operator_max
              op_end = pos + 1
              operator = if byte == 12
                           second = data.getbyte(pos + 1)
                           fail!(tag, "truncated escaped DICT operator") if second.nil?

                           op_end = pos + 2
                           [12, second]
                         else
                           byte
                         end
              raw = data.byteslice(entry_start, op_end - entry_start)
              entries << DictEntry.new(operator, stack.dup, raw)
              stack.clear
              pos = op_end
              entry_start = pos
            else
              value, pos = read_dict_operand(data, pos, tag, cff2: cff2)
              stack << value
            end
          end

          fail!(tag, "DICT ends with operands and no operator") unless stack.empty?

          entries
        end

        def read_dict_operand(data, pos, tag, cff2: false)
          byte = data.getbyte(pos)
          fail!(tag, "truncated DICT operand at #{pos}") if byte.nil?

          case byte
          when 28
            [i16(data, pos + 1, tag), pos + 3]
          when 29
            bytes = byteslice(data, pos + 1, 4, tag)
            value = bytes.unpack1("l>")
            [value, pos + 5]
          when 30
            decode_real(data, pos + 1, tag)
          when 32..246
            [byte - 139, pos + 1]
          when 247..250
            second = data.getbyte(pos + 1)
            fail!(tag, "truncated DICT operand at #{pos}") if second.nil?

            [(byte - 247) * 256 + second + 108, pos + 2]
          when 251..254
            second = data.getbyte(pos + 1)
            fail!(tag, "truncated DICT operand at #{pos}") if second.nil?

            [-(byte - 251) * 256 - second - 108, pos + 2]
          else
            fail!(tag, "unsupported DICT operand byte #{byte} at #{pos}")
          end
        end

        def decode_real(data, pos, tag)
          nibbles = []
          loop do
            byte = data.getbyte(pos)
            fail!(tag, "truncated DICT real number") if byte.nil?

            pos += 1
            high = byte >> 4
            break if high == 0x0F

            nibbles << high
            low = byte & 0x0F
            break if low == 0x0F

            nibbles << low
          end

          text = +""
          nibbles.each do |nibble|
            case nibble
            when 0..9 then text << nibble.to_s
            when 0x0A then text << "."
            when 0x0B then text << "e"
            when 0x0C then text << "e-"
            when 0x0E then text << "-"
            when 0x0D then fail!(tag, "reserved nibble in DICT real number")
            end
          end
          [text.to_f, pos]
        end

        def encode_dict_operator(operator)
          operator.is_a?(Array) ? operator.pack("C*") : [operator].pack("C")
        end

        # Encode a DICT integer using the shortest standard encoding.
        def encode_dict_integer(value)
          case value
          when -107..107
            [value + 139].pack("C")
          when 108..1131
            v = value - 108
            [(v >> 8) + 247, v & 0xFF].pack("CC")
          when -1131..-108
            v = -value - 108
            [(251 - (v >> 8)), (256 - (v & 0xFF)) & 0xFF].pack("CC")
          when -32768..32767
            [28, value].pack("Cn")
          else
            encode_dict_int32(value)
          end
        end

        # Fixed 5-byte integer encoding (operator 29 + int32), used for
        # patched operands so rebuilding a DICT cannot change its size.
        def encode_dict_int32(value)
          [29].pack("C") + [value].pack("l>")
        end
      end
    end
  end
end
