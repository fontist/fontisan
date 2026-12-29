# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Bounds-checked big-endian integer helpers for raw OpenType tables.
      module BinaryHelpers
        module_function

        def u16(data, pos)
          bytes = data[pos, 2]
          raise CorruptedTableError, "Unexpected end of table at #{pos}" if bytes.nil? || bytes.bytesize < 2

          bytes.unpack1("n")
        end

        def i16(data, pos)
          value = u16(data, pos)
          value >= 0x8000 ? value - 0x10000 : value
        end

        def u24(data, pos)
          bytes = data[pos, 3]
          raise CorruptedTableError, "Unexpected end of table at #{pos}" if bytes.nil? || bytes.bytesize < 3

          bytes.unpack("C3").inject(0) { |acc, b| (acc << 8) | b }
        end

        def u32(data, pos)
          bytes = data[pos, 4]
          raise CorruptedTableError, "Unexpected end of table at #{pos}" if bytes.nil? || bytes.bytesize < 4

          bytes.unpack1("N")
        end

        def f2dot14(data, pos)
          i16(data, pos) / 16384.0
        end

        def bytes(data, pos, length)
          raise CorruptedTableError, "Unexpected end of table at #{pos}" if pos.negative? || length.negative?

          slice = data[pos, length]
          raise CorruptedTableError, "Unexpected end of table at #{pos}" if slice.nil? || slice.bytesize < length

          slice
        end

        def p16(value)
          [value].pack("n")
        end

        def p32(value)
          [value].pack("N")
        end

        def clamp_i16(value)
          value.clamp(-32_768, 32_767)
        end

        def clamp_u16(value)
          value.clamp(0, 65_535)
        end

        def ot_round(value)
          (value + 0.5).floor
        end

        def class_def_length(data, pos)
          case u16(data, pos)
          when 1 then 6 + (u16(data, pos + 2) * 2)
          when 2 then 4 + (u16(data, pos + 2) * 6)
          else raise CorruptedTableError, "Unsupported ClassDef format"
          end
        end

        def coverage_length(data, pos)
          case u16(data, pos)
          when 1 then 4 + (u16(data, pos + 2) * 2)
          when 2 then 4 + (u16(data, pos + 2) * 6)
          else raise CorruptedTableError, "Unsupported Coverage format"
          end
        end
      end
    end
  end
end
