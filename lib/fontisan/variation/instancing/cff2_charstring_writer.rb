# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Encodes an interpreted CFF2 glyph path (absolute move_to/line_to/
      # curve_to commands) as a static CFF2 CharString without blend or
      # vsindex operators. CFF2 CharStrings end implicitly; no endchar is
      # emitted. Fractional coordinates are preserved as 16.16 fixed-point
      # operands.
      class Cff2CharstringWriter
        MOVETO = 21
        LINETO = 5
        RRCURVETO = 8

        # @param path [Array<Hash>] commands from Cff::CharString#path
        # @return [String] binary CFF2 CharString
        def self.write(path)
          new.write(path)
        end

        def initialize
          @out = +"".b
          @x = 0.0
          @y = 0.0
        end

        def write(path)
          path.each do |command|
            case command[:type]
            when :move_to then write_move(command)
            when :line_to then write_line(command)
            when :curve_to then write_curve(command)
            end
          end
          @out
        end

        private

        def write_move(command)
          x = command[:x].to_f
          y = command[:y].to_f
          emit_operands(x - @x, y - @y)
          @out << MOVETO.chr
          move_to(x, y)
        end

        def write_line(command)
          x = command[:x].to_f
          y = command[:y].to_f
          emit_operands(x - @x, y - @y)
          @out << LINETO.chr
          move_to(x, y)
        end

        def write_curve(command)
          x1 = command[:x1].to_f
          y1 = command[:y1].to_f
          x2 = command[:x2].to_f
          y2 = command[:y2].to_f
          x = command[:x].to_f
          y = command[:y].to_f
          emit_operands(x1 - @x, y1 - @y, x2 - x1, y2 - y1, x - x2, y - y2)
          @out << RRCURVETO.chr
          move_to(x, y)
        end

        def move_to(x, y)
          @x = x
          @y = y
        end

        def emit_operands(*values)
          values.each { |value| emit_number(value) }
        end

        def emit_number(value)
          integer = value.round
          if (value - integer).abs < 1e-6
            emit_integer(integer)
          else
            @out << 255.chr << [(value * 65_536).round].pack("l>")
          end
        end

        def emit_integer(value)
          if value.between?(-107, 107)
            @out << (value + 139).chr
          elsif value.between?(108, 1131)
            adjusted = value - 108
            @out << (247 + (adjusted / 256)).chr << (adjusted % 256).chr
          elsif value.between?(-1131, -108)
            adjusted = -value - 108
            @out << (251 + (adjusted / 256)).chr << (adjusted % 256).chr
          elsif value.between?(-32_768, 32_767)
            @out << 28.chr << [value].pack("s>")
          else
            @out << 255.chr << [(value * 65_536).round].pack("l>")
          end
        end
      end
    end
  end
end
