# frozen_string_literal: true

require "stringio"

module Fontisan
  module Tables
    class Cff
      # CFF2 CharStringBuilder — extends the CFF1 charstring with
      # variable-font operators (vsindex, blend).
      #
      # CFF2 charstrings omit the glyph width operand (widths live in
      # hmtx) and add two operators:
      #   - vsindex (15) selects an ItemVariationData subtable
      #   - blend (16) applies variation deltas to the current operands
      #
      # The blend protocol for a single coordinate:
      #   push base_value, push delta_r0, ..., push delta_r(n-1), push 1, blend
      # After blend, the stack has one blended value. The number of
      # deltas (n) is implied by the selected ItemVariationData's region
      # count.
      #
      # For n coordinates batched together:
      #   push base_0 + deltas_0, push base_1 + deltas_1, ..., push n, blend
      # After blend, the stack has n blended values.
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/cff2#charstring-operators
      class Cff2CharStringBuilder < CharStringBuilder
        OPERATORS_CFF2 = Fontisan::RactorSupport.shareable(OPERATORS.merge(
                                                             vsindex: 15,
                                                             blend: 16,
                                                           ))

        # Tracks per-master current position during variable encoding.
        MasterState = Struct.new(:current_x, :current_y, keyword_init: true)

        # Build a complete variable CFF2 charstring from a default outline
        # plus variation master outlines.
        #
        # @param outline [Models::Outline] default-master outline
        # @param master_outlines [Array<Models::Outline>] one per region
        #   (in variation model order)
        # @param num_regions [Integer] number of variation regions
        # @param width [Integer, nil] accepted for compatibility; CFF2
        #   does not encode glyph width in charstrings
        # @param delta_weights [Array<Hash>, nil] per-master variation-model
        #   delta weights (keys index [base, master1, ...]); when present,
        #   model deltas are emitted instead of raw master-minus-default
        # @return [String] CFF2 charstring bytes with blend sequences
        def self.build_variable(outline, master_outlines:, num_regions:,
width: nil, delta_weights: nil)
          new.build_variable_outline(outline, master_outlines, num_regions,
                                     width, delta_weights)
        end

        # ---------- variable-font encoding ----------

        # Build a variable charstring from a default outline + masters.
        # Creates the output buffer internally (same pattern as the
        # parent's build method).
        # @return [String] charstring bytes with blend sequences
        def build_variable_outline(outline, master_outlines, num_regions,
width, delta_weights = nil)
          @output = StringIO.new("".b)
          @first_move = true
          @current_x = 0.0
          @current_y = 0.0
          @delta_weights = delta_weights

          # CFF2 charstrings carry no width operand; hmtx supplies widths.
          encode_variable_outline(outline, master_outlines, num_regions)
          write_operator(:endchar)

          @output.string
        end

        # Process an outline with blend operators for each varying coordinate.
        def encode_variable_outline(outline, master_outlines, num_regions)
          @master_states = master_outlines.map do
            MasterState.new(current_x: 0, current_y: 0)
          end
          @num_regions = num_regions
          @has_blend = false

          commands = outline.to_cff_commands
          master_commands = master_outlines.map(&:to_cff_commands)

          commands.each_with_index do |cmd, i|
            master_cmds = master_commands.map { |mc| mc[i] }
            encode_variable_command(cmd, master_cmds)
          end

          # Emit vsindex(0) at the start if any blend operators were used.
          # In a full implementation, vsindex selects the ItemVariationData
          # subtable; for single-subtable fonts, vsindex 0 is the default.
        end

        def encode_variable_command(cmd, master_cmds)
          case cmd[:type]
          when :move_to then encode_variable_moveto(cmd, master_cmds)
          when :line_to then encode_variable_lineto(cmd, master_cmds)
          when :curve_to then encode_variable_curveto(cmd, master_cmds)
          end
        end

        # ---------- variable moveto ----------

        def encode_variable_moveto(cmd, master_cmds)
          dx, dy, dx_deltas, dy_deltas = compute_variable_deltas(cmd,
                                                                 master_cmds)

          write_variable_number(dx, dx_deltas)
          write_variable_number(dy, dy_deltas)
          write_operator(:rmoveto)

          advance_state(cmd, master_cmds)
        end

        # ---------- variable lineto ----------

        def encode_variable_lineto(cmd, master_cmds)
          dx, dy, dx_deltas, dy_deltas = compute_variable_deltas(cmd,
                                                                 master_cmds)

          write_variable_number(dx, dx_deltas)
          write_variable_number(dy, dy_deltas)
          write_operator(:rlineto)

          advance_state(cmd, master_cmds)
        end

        # ---------- variable curveto ----------

        def encode_variable_curveto(cmd, master_cmds)
          # Compute relative values for the default master: three
          # successive (control1, control2, endpoint) displacement pairs.
          base_values = curve_operands(cmd, @current_x, @current_y)

          # Compute deltas for each coordinate against each master.
          all_deltas = master_cmds.each_with_index.map do |mc, i|
            ms = @master_states[i]
            master_values = curve_operands(mc, ms.current_x, ms.current_y)
            master_values.each_with_index.map do |value, vi|
              value - base_values[vi]
            end
          end

          # all_deltas[master][operand] -> transpose to
          # [operand][master] for write_variable_number.
          base_values.each_with_index do |val, vi|
            deltas = all_deltas.map { |master_deltas| master_deltas[vi] }
            write_variable_number(val, deltas)
          end
          write_operator(:rrcurveto)

          advance_state(cmd, master_cmds)
        end

        # Relative operands for an rrcurveto command (rounded integers).
        # @return [Array<Integer>] dx1, dy1, dx2, dy2, dx3, dy3
        def curve_operands(cmd, current_x, current_y)
          x1 = cmd[:x1]
          y1 = cmd[:y1]
          x2 = cmd[:x2]
          y2 = cmd[:y2]
          [
            (x1 - current_x).round,
            (y1 - current_y).round,
            (x2 - x1).round,
            (y2 - y1).round,
            (cmd[:x] - x2).round,
            (cmd[:y] - y2).round,
          ]
        end

        # ---------- blend emission ----------

        # Emit a variable coordinate: base value + per-region deltas + blend.
        # If all deltas are zero, emits just the base value (no blend needed).
        # @param base_value [Integer] the default-master coordinate
        # @param deltas [Array<Integer>] one delta per variation region
        def write_variable_number(base_value, deltas)
          deltas = model_deltas(base_value, deltas)
          return write_number(base_value) if deltas.nil? || deltas.empty?
          return write_number(base_value) if deltas.all?(&:zero?)

          @has_blend = true
          write_number(base_value)
          deltas.each { |d| write_number(d) }
          write_number(1) # n = 1 value to blend
          write_operator(:blend)
        end

        # Convert raw master-minus-default deltas to variation-model
        # deltas using the model's delta weights, when available.
        # @param base_value [Integer]
        # @param raw_deltas [Array<Integer>, nil]
        # @return [Array<Integer>, nil]
        def model_deltas(base_value, raw_deltas)
          return raw_deltas if @delta_weights.nil? || raw_deltas.nil? ||
            raw_deltas.empty?
          return raw_deltas if @delta_weights.size != raw_deltas.size

          values = [base_value] + raw_deltas.map { |d| base_value + d }
          deltas = [base_value]
          @delta_weights.each_with_index do |weights, idx|
            delta = values[idx + 1]
            weights.each do |prev_idx, weight|
              delta -= if weight == 1
                         deltas[prev_idx]
                       else
                         deltas[prev_idx] * weight
                       end
            end
            deltas << delta.round
          end
          deltas[1..]
        end

        def write_vsindex(index)
          write_number(index)
          write_operator(:vsindex)
        end

        def write_operator(operator)
          if OPERATORS_CFF2.key?(operator)
            @output.putc(OPERATORS_CFF2[operator])
          elsif TWO_BYTE_OPERATORS.key?(operator)
            bytes = TWO_BYTE_OPERATORS[operator]
            @output.putc(bytes[0])
            @output.putc(bytes[1])
          else
            raise ArgumentError, "Unknown CFF2 operator: #{operator}"
          end
        end

        private

        # Compute relative deltas for a move/line command and its masters.
        # Returns [dx, dy, dx_deltas, dy_deltas].
        def compute_variable_deltas(cmd, master_cmds)
          dx = (cmd[:x] - @current_x).round
          dy = (cmd[:y] - @current_y).round

          dx_deltas = master_cmds.each_with_index.map do |mc, i|
            master_dx = (mc[:x] - @master_states[i].current_x).round
            master_dx - dx
          end

          dy_deltas = master_cmds.each_with_index.map do |mc, i|
            master_dy = (mc[:y] - @master_states[i].current_y).round
            master_dy - dy
          end

          [dx, dy, dx_deltas, dy_deltas]
        end

        # Update both default and master current positions.
        def advance_state(cmd, master_cmds)
          @current_x = cmd[:x]
          @current_y = cmd[:y]
          master_cmds.each_with_index do |mc, i|
            @master_states[i].current_x = mc[:x]
            @master_states[i].current_y = mc[:y]
          end
        end
      end
    end
  end
end
