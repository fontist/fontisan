# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Converts TrueType quadratic contours into exact cubic path commands
      # whose coordinates are linear combinations of the source point
      # coordinates.
      #
      # A coordinate is a Hash of point index => coefficient. Because
      # quadratic-to-cubic degree elevation is linear, applying the same
      # linear combination to per-point variation deltas yields the cubic
      # control-point deltas for every variation region:
      #
      #   C1 = P0 + 2/3 (Q - P0)
      #   C2 = P2 + 2/3 (Q - P2)
      #
      # Contours follow the TrueType spline rules, including implied
      # on-curve midpoints between consecutive off-curve points and
      # contours that start on an off-curve point.
      module LinearPath
        # @return [Hash<Integer, Float>] coordinate expression for point +index+
        def self.point(index)
          { index => 1.0 }
        end

        # Midpoint of two point indexes.
        #
        # @param first [Integer]
        # @param second [Integer]
        # @return [Hash<Integer, Float>]
        def self.midpoint(first, second)
          return point(first) if first == second

          { first => 0.5, second => 0.5 }
        end

        # Add two coordinate expressions.
        #
        # @param left [Hash<Integer, Float>]
        # @param right [Hash<Integer, Float>]
        # @return [Hash<Integer, Float>]
        def self.add(left, right)
          result = left.dup
          right.each do |index, coefficient|
            value = (result[index] || 0.0) + coefficient
            if value.zero?
              result.delete(index)
            else
              result[index] = value
            end
          end
          result
        end

        # Scale a coordinate expression.
        #
        # @param expression [Hash<Integer, Float>]
        # @param factor [Float]
        # @return [Hash<Integer, Float>]
        def self.scale(expression, factor)
          return {} if factor.zero?

          expression.transform_values { |value| value * factor }
        end

        # Subtract two coordinate expressions.
        #
        # @param left [Hash<Integer, Float>]
        # @param right [Hash<Integer, Float>]
        # @return [Hash<Integer, Float>]
        def self.subtract(left, right)
          add(left, scale(right, -1.0))
        end

        # Evaluate a coordinate expression against point coordinate values.
        #
        # @param expression [Hash<Integer, Float>]
        # @param values [Array<Numeric>]
        # @return [Float]
        def self.evaluate(expression, values)
          expression.sum { |index, coefficient| values[index].to_f * coefficient }
        end

        # Build cubic commands from TrueType contours.
        #
        # @param end_pts [Array<Integer>] last point index of each contour
        # @param on_curve [Array<Boolean>] per-point on-curve flags
        # @return [Array<Hash>] absolute cubic commands with linear coords
        def self.cubic_commands(end_pts, on_curve)
          commands = []
          start_index = 0
          end_pts.each do |last_index|
            append_contour(commands, start_index, last_index, on_curve)
            start_index = last_index + 1
          end
          commands
        end

        # Evaluate linear cubic commands at concrete point coordinates.
        #
        # @param commands [Array<Hash>] linear commands
        # @param x_values [Array<Numeric>] x coordinate per point
        # @param y_values [Array<Numeric>] y coordinate per point
        # @return [Array<Hash>] numeric absolute commands
        def self.evaluate_commands(commands, x_values, y_values)
          commands.map do |command|
            case command[:type]
            when :move_to, :line_to
              {
                type: command[:type],
                x: evaluate(command[:x], x_values),
                y: evaluate(command[:y], y_values),
              }
            when :curve_to
              {
                type: :curve_to,
                x1: evaluate(command[:x1], x_values),
                y1: evaluate(command[:y1], y_values),
                x2: evaluate(command[:x2], x_values),
                y2: evaluate(command[:y2], y_values),
                x: evaluate(command[:x], x_values),
                y: evaluate(command[:y], y_values),
              }
            end
          end
        end

        # Append one contour's cubic commands.
        #
        # @param commands [Array<Hash>] accumulator
        # @param first_index [Integer] first point index of the contour
        # @param last_index [Integer] last point index of the contour
        # @param on_curve [Array<Boolean>] per-point on-curve flags
        def self.append_contour(commands, first_index, last_index, on_curve)
          return if first_index > last_index

          indexes = (first_index..last_index).to_a
          if indexes.length == 1
            origin = point(indexes.first)
            commands << { type: :move_to, x: origin, y: origin }
            return
          end

          start_position = indexes.index { |index| on_curve[index] }
          if start_position.nil?
            append_all_off_curve_contour(commands, indexes)
          else
            append_on_curve_contour(commands, indexes, start_position, on_curve)
          end
        end
        private_class_method :append_contour

        # Contour with at least one on-curve point: rotate it to start on an
        # on-curve point and emit quadratic segments as exact cubics.
        def self.append_on_curve_contour(commands, indexes, start_position,
on_curve)
          ordered = indexes.rotate(start_position)
          start = point(ordered.first)
          commands << { type: :move_to, x: start, y: start }

          current = start
          pending_control = nil
          ordered[1..].each do |index|
            if on_curve[index]
              current = if pending_control
                          append_quadratic(commands, current,
                                           point(pending_control), point(index))
                        else
                          endpoint = point(index)
                          commands << { type: :line_to, x: endpoint,
                                        y: endpoint }
                          endpoint
                        end
              pending_control = nil
            else
              if pending_control
                midpoint = midpoint(pending_control, index)
                current = append_quadratic(commands, current,
                                           point(pending_control), midpoint)
              end
              pending_control = index
            end
          end

          # A trailing off-curve control closes with a curve back to the
          # on-curve start; a trailing on-curve point closes implicitly with
          # a straight line in both TrueType and CFF.
          return unless pending_control

          append_quadratic(commands, current, point(pending_control), start)
        end
        private_class_method :append_on_curve_contour

        # Contour made entirely of off-curve points: implied on-curve points
        # are the midpoints between consecutive controls.
        def self.append_all_off_curve_contour(commands, indexes)
          count = indexes.length
          start = midpoint(indexes.last, indexes.first)
          commands << { type: :move_to, x: start, y: start }

          current = start
          indexes.each_with_index do |index, position|
            endpoint = if position == count - 1
                         start
                       else
                         midpoint(index, indexes[position + 1])
                       end
            current = append_quadratic(commands, current, point(index), endpoint)
          end
          current
        end
        private_class_method :append_all_off_curve_contour

        # Emit one quadratic segment as an exactly equivalent cubic.
        #
        # @return [Hash<Integer, Float>] the segment's endpoint expression
        def self.append_quadratic(commands, start, control, endpoint)
          control_first = add(scale(start, 1.0 / 3.0),
                              scale(control, 2.0 / 3.0))
          control_second = add(scale(endpoint, 1.0 / 3.0),
                               scale(control, 2.0 / 3.0))
          commands << {
            type: :curve_to,
            x1: control_first, y1: control_first,
            x2: control_second, y2: control_second,
            x: endpoint, y: endpoint
          }
          endpoint
        end
        private_class_method :append_quadratic
      end
    end
  end
end
