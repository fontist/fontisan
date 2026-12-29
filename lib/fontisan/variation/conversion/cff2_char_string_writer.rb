# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Encodes a variable cubic path as a CFF2 Type 2 CharString with blend
      # operators.
      #
      # CFF2 CharString differences from CFF1 used here:
      # - no width operand (advance width lives in hmtx / HVAR)
      # - `vsindex` is operator 15 and `blend` is operator 16 (the DICT
      #   operators 22/23 do not apply to CharStrings)
      # - a CharString has no mandatory endchar; it ends at the end of its
      #   data (an empty glyph is the empty CharString)
      #
      # A blended operand is emitted as `base delta_0 ... delta_(r-1) 1 blend`
      # (one value blended with r deltas), where r is the region count of
      # ItemVariationData subtable 0 (the default vsindex).
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/cff2
      class Cff2CharStringWriter
        RMOVETO = 21
        RLINETO = 5
        RRCURVETO = 8
        BLEND = 16

        # Encode a variable path for one glyph.
        #
        # @param commands [Array<Hash>] variable cubic commands
        # @param region_count [Integer] number of regions in the selected
        #   ItemVariationData subtable
        # @param region_indexes [Array<Integer>, nil] global region indexes
        #   selected by the subtable (nil = identity 0...region_count)
        # @param vsindex [Integer] ItemVariationData subtable index (0 is
        #   the default and needs no vsindex operator)
        # @return [String] CharString bytes (empty for an empty glyph)
        def self.encode(commands, region_count, region_indexes: nil,
                        vsindex: 0)
          new(region_count, region_indexes: region_indexes,
                            vsindex: vsindex).encode(commands)
        end

        # @param region_count [Integer]
        # @param region_indexes [Array<Integer>, nil]
        # @param vsindex [Integer]
        def initialize(region_count, region_indexes: nil, vsindex: 0)
          @region_count = region_count
          @region_indexes = region_indexes
          @vsindex = vsindex
        end

        # @param commands [Array<Hash>] variable cubic commands
        # @return [String]
        def encode(commands)
          output = String.new(encoding: Encoding::BINARY)
          return output if commands.empty?

          @output = output
          emit_vsindex if @vsindex.positive?
          current_x = BlendedNumber.zero(@region_count)
          current_y = BlendedNumber.zero(@region_count)

          commands.each do |command|
            case command[:type]
            when :move_to
              emit_values(
                command[:x].subtract(current_x),
                command[:y].subtract(current_y),
              )
              @output << RMOVETO.chr
            when :line_to
              emit_values(
                command[:x].subtract(current_x),
                command[:y].subtract(current_y),
              )
              @output << RLINETO.chr
            when :curve_to
              x1 = command[:x1]
              y1 = command[:y1]
              x2 = command[:x2]
              y2 = command[:y2]
              x = command[:x]
              y = command[:y]
              emit_values(
                x1.subtract(current_x),
                y1.subtract(current_y),
                x2.subtract(x1),
                y2.subtract(y1),
                x.subtract(x2),
                y.subtract(y2),
              )
              @output << RRCURVETO.chr
            end
            current_x = command[:x]
            current_y = command[:y]
          end

          @output
        end

        private

        # Emit the vsindex operator (15) selecting the ItemVariationData
        # subtable for this CharString.
        def emit_vsindex
          write_number(@vsindex)
          @output << 15.chr
        end

        # Emit all operands of one path operator.
        def emit_values(*values)
          values.each { |value| emit_value(value) }
        end

        # Deltas of +value+ in the selected subtable's region order.
        def selected_deltas(value)
          if @region_indexes
            @region_indexes.map { |index| value.deltas[index] || 0 }
          else
            value.deltas
          end
        end

        # Emit one operand, blending when it carries any non-zero delta.
        def emit_value(value)
          deltas = selected_deltas(value)
          return write_number(value.base) if deltas.all?(&:zero?)

          write_number(value.base)
          deltas.each { |delta| write_number(delta) }
          write_number(1)
          @output << BLEND.chr
        end

        # Write a Type 2 charstring number.
        #
        # @param value [Integer]
        def write_number(value)
          if value >= -107 && value <= 107
            @output << (value + 139).chr
          elsif value >= 108 && value <= 1131
            adjusted = value - 108
            @output << (247 + (adjusted / 256)).chr
            @output << (adjusted % 256).chr
          elsif value >= -1131 && value <= -108
            adjusted = -value - 108
            @output << (251 + (adjusted / 256)).chr
            @output << (adjusted % 256).chr
          elsif value >= -32_768 && value <= 32_767
            @output << 28.chr
            @output << [value].pack("s>")
          else
            write_fixed(value)
          end
        end

        # Write a 16.16 fixed-point number for values outside int16.
        def write_fixed(value)
          fixed = value * 65_536
          unless fixed >= -(2**31) && fixed <= (2**31) - 1
            raise Fontisan::VariationConversionError,
                  "CharString coordinate #{value} exceeds the 16.16 fixed range"
          end

          @output << 255.chr
          @output << [fixed].pack("l>")
        end
      end
    end
  end
end
