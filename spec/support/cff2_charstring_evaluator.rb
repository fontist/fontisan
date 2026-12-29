# frozen_string_literal: true

require "stringio"

module Fontisan
  module SpecHelpers
    # Minimal CFF2 charstring evaluator for specs: decodes numbers,
    # blend/subr calls, drawing operators, and hint operators. Produces
    # absolute path commands (with blend scalars applied) and hint records.
    module Cff2CharStringEvaluator
      module_function

      # Evaluate CFF2 charstring bytes.
      #
      # @param bytes [String] charstring bytes
      # @param global_subrs [Array<String>] global subroutines
      # @param local_subrs [Array<String>] local subroutines
      # @param region_scalars [Array<Float>] scalars per variation region
      # @return [Hash] { path: [...], hints: [...] }
      def evaluate(bytes, global_subrs: [], local_subrs: [],
                   region_scalars: [])
        state = {
          stack: [],
          path: [],
          hints: [],
          x: 0.0,
          y: 0.0,
          stems: 0,
          done: false,
        }
        execute(bytes, state, global_subrs.map(&:b), local_subrs.map(&:b),
                region_scalars)
        { path: state[:path], hints: state[:hints] }
      end

      # Decode a CFF2 table's regions from the embedded VariationStore.
      # @param cff2_bytes [String]
      # @return [Hash] { axis_count:, regions: [[{start:,peak:,end:}, ...]] }
      def read_regions(cff2_bytes)
        reader = Tables::Cff2::TableReader.new(cff2_bytes)
        reader.read_top_dict
        offset = reader.top_dict[24]
        return nil unless offset

        length = cff2_bytes.byteslice(offset, 2).unpack1("n")
        store = cff2_bytes.byteslice(offset + 2, length)
        region_list_offset = store.byteslice(2, 4).unpack1("N")
        header = store.byteslice(region_list_offset, 4)
        axis_count, region_count = header.unpack("n2")
        regions = Array.new(region_count) do |region_idx|
          Array.new(axis_count) do |axis_idx|
            pos = region_list_offset + 4 +
              (region_idx * axis_count + axis_idx) * 6
            start_c, peak_c, end_c = store.byteslice(pos, 6).unpack("s>3")
            {
              start: start_c / 16_384.0,
              peak: peak_c / 16_384.0,
              end: end_c / 16_384.0,
            }
          end
        end
        { axis_count: axis_count, regions: regions }
      end

      # Read table sections needed by the evaluator.
      # @param cff2_bytes [String]
      # @return [Hash] :charstrings (Array<String>), :global_subrs,
      #   :top_dict
      def read_sections(cff2_bytes)
        reader = Tables::Cff2::TableReader.new(cff2_bytes)
        reader.read_top_dict
        reader.read_header
        global_offset = reader.header[:header_size] +
          reader.header[:top_dict_length]
        global_index = Tables::Cff2::Index.read(cff2_bytes, global_offset)
        charstrings_offset = reader.top_dict[17]
        charstrings_index =
          Tables::Cff2::Index.read(cff2_bytes, charstrings_offset)
        {
          top_dict: reader.top_dict,
          global_subrs: global_index.to_a,
          charstrings: charstrings_index.to_a,
        }
      end

      def execute(bytes, state, global_subrs, local_subrs, scalars,
                  stop_on_return: false)
        pos = 0
        while pos < bytes.bytesize && !state[:done]
          byte = bytes.getbyte(pos)
          if operand_byte?(byte)
            value, pos = read_number(bytes, pos)
            state[:stack] << value
            next
          end
          if byte == 12
            op = [12, bytes.getbyte(pos + 1)]
            pos += 2
          else
            op = byte
            pos += 1
          end
          pos = execute_operator(op, bytes, pos, state, global_subrs,
                                 local_subrs, scalars)
          break if stop_on_return && op == 11
        end
      end

      def execute_operator(operator, bytes, pos, state, global_subrs,
                           local_subrs, scalars)
        stack = state[:stack]
        case operator
        when 16 then blend(state, scalars)
        when 15 then stack.pop
        when 21
          dy = stack.pop
          dx = stack.pop
          state[:x] += dx
          state[:y] += dy
          state[:path] << { type: :move_to, x: state[:x], y: state[:y] }
          stack.clear
        when 4
          dy = stack.pop
          state[:y] += dy
          state[:path] << { type: :move_to, x: state[:x], y: state[:y] }
          stack.clear
        when 22
          dx = stack.pop
          state[:x] += dx
          state[:path] << { type: :move_to, x: state[:x], y: state[:y] }
          stack.clear
        when 5
          until stack.empty?
            dx = stack.shift
            dy = stack.shift
            state[:x] += dx
            state[:y] += dy
            state[:path] << { type: :line_to, x: state[:x], y: state[:y] }
          end
        when 8
          until stack.size < 6
            dx1, dy1, dx2, dy2, dx3, dy3 = stack.shift(6)
            x1 = state[:x] + dx1
            y1 = state[:y] + dy1
            x2 = x1 + dx2
            y2 = y1 + dy2
            state[:x] = x2 + dx3
            state[:y] = y2 + dy3
            state[:path] << {
              type: :curve_to,
              x1: x1, y1: y1, x2: x2, y2: y2,
              x: state[:x], y: state[:y]
            }
          end
          stack.clear
        when 1, 3, 18, 23
          state[:hints] << { op: operator, operands: stack.dup }
          state[:stems] += stack.size / 2
          stack.clear
        when 19, 20
          state[:hints] << { op: operator, operands: stack.dup }
          state[:stems] += stack.size / 2
          mask_bytes = (state[:stems] + 7) / 8
          state[:hints].last[:mask] = bytes.byteslice(pos, mask_bytes)
          pos += mask_bytes
          stack.clear
        when 10
          subr_index = stack.pop.to_i + bias(local_subrs.size)
          execute(local_subrs[subr_index], state, global_subrs, local_subrs,
                  scalars, stop_on_return: true)
        when 29
          subr_index = stack.pop.to_i + bias(global_subrs.size)
          execute(global_subrs[subr_index], state, global_subrs, local_subrs,
                  scalars, stop_on_return: true)
        when 11
          nil
        when 14
          state[:done] = true
        else
          stack.clear
        end
        pos
      end

      def blend(state, scalars)
        stack = state[:stack]
        num_values = stack.pop.to_i
        region_count = scalars.size
        operands = stack.pop(num_values * (region_count + 1))
        num_values.times do |i|
          offset = i * (region_count + 1)
          base = operands[offset]
          deltas = operands[offset + 1, region_count] || []
          blended = base.to_f
          deltas.each_with_index do |delta, region_idx|
            blended += delta.to_f * scalars[region_idx].to_f
          end
          stack << blended
        end
      end

      def bias(count)
        return 107 if count < 1240
        return 1131 if count < 33_900

        32_768
      end

      def operand_byte?(byte)
        !(byte <= 31 && byte != 28)
      end

      def read_number(bytes, pos)
        byte = bytes.getbyte(pos)
        case byte
        when 28
          b1 = bytes.getbyte(pos + 1)
          b2 = bytes.getbyte(pos + 2)
          value = (b1 << 8) | b2
          value -= 0x10000 if value > 0x7FFF
          [value, pos + 3]
        when 32..246
          [byte - 139, pos + 1]
        when 247..250
          b2 = bytes.getbyte(pos + 1)
          [(byte - 247) * 256 + b2 + 108, pos + 2]
        when 251..254
          b2 = bytes.getbyte(pos + 1)
          [-(byte - 251) * 256 - b2 - 108, pos + 2]
        when 255
          raw = bytes.byteslice(pos + 1, 4).unpack1("l>")
          [raw / 65_536.0, pos + 5]
        else
          raise ArgumentError, "invalid CFF2 charstring byte: #{byte}"
        end
      end
    end
  end
end
