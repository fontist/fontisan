# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Converts a CFF2 cubic outline (default plus per-region cubic
      # coordinate deltas) into a TrueType quadratic outline, with a shared
      # subdivision plan across the default and every variation master.
      #
      # Each cubic segment is recursively mid-point subdivided until a
      # single-quadratic approximation stays within +tolerance+ for the
      # default master and for every variation master. Because the
      # subdivision and the quadratic control-point formula
      #
      #   Q = 3/4 (P1 + P2) - 1/4 (P0 + P3)
      #
      # are linear in the cubic control points, the same subdivision plan
      # applies to every master and yields per-region quadratic point
      # deltas ready for gvar.
      class Cff2QuadraticBuilder
        COORD_KEYS = CubicVariablePath::COORD_KEYS

        # Sample parameters used to measure cubic-vs-quadratic error.
        SAMPLE_TS = [0.2, 0.4, 0.5, 0.6, 0.8].freeze
        DEFAULT_TOLERANCE = 0.5
        MAX_DEPTH = 8

        # Blended point with integer base coordinates and integer per-region
        # deltas (the gvar/TTF point representation).
        StoredPoint = Struct.new(:x, :y, :on_curve, keyword_init: true)

        # Float point with per-region float deltas (used while subdividing).
        MasterPoint = Struct.new(:x, :y, :dx, :dy, keyword_init: true)

        # Result outline with default points and per-region integer deltas.
        Outline = Struct.new(:x, :y, :on_curve, :end_pts, :x_deltas,
                             :y_deltas, keyword_init: true) do
          def point_count
            x.length
          end

          def contour_count
            end_pts.length
          end
        end

        # Convert one glyph.
        #
        # @param default_commands [Array<Hash>] absolute cubic path
        # @param region_commands [Array<Array<Hash>|nil>] per-region delta
        #   command arrays (nil = no deltas for that region)
        # @param region_count [Integer]
        # @param tolerance [Float]
        # @return [Outline]
        def self.build(default_commands, region_commands, region_count,
                       tolerance: DEFAULT_TOLERANCE)
          new(default_commands, region_commands, region_count,
              tolerance: tolerance).build
        end

        # @param default_commands [Array<Hash>]
        # @param region_commands [Array<Array<Hash>|nil>]
        # @param region_count [Integer]
        # @param tolerance [Float]
        def initialize(default_commands, region_commands, region_count,
                       tolerance:)
          @commands = default_commands
          @region_commands = region_commands
          @region_count = region_count
          @tolerance = tolerance
          @contours = []
          @current = nil
        end

        # @return [Outline]
        def build
          @commands.each_with_index do |command, index|
            case command[:type]
            when :move_to
              start_new_contour(command, index)
            when :line_to
              append_line(command, index)
            when :curve_to
              append_curve(command, index)
            end
          end
          finalize_outline
        end

        private

        # Start a new contour with its move_to point.
        def start_new_contour(command, index)
          point = master_point(index, :x, :y)
          @current = point
          @contours << [store_point(point, true)]
        end

        # Append a line_to endpoint.
        def append_line(command, index)
          point = master_point(index, :x, :y)
          @current = point
          @contours.last << store_point(point, true)
        end

        # Subdivide and approximate a cubic segment as quadratics.
        def append_curve(command, index)
          p0 = @current
          p1 = master_point(index, :x1, :y1)
          p2 = master_point(index, :x2, :y2)
          p3 = master_point(index, :x, :y)

          default_cubic = [vector(p0), vector(p1), vector(p2), vector(p3)]
          active = active_delta_cubics(p0, p1, p2, p3)
          leaves = subdivide(default_cubic, active, 0)

          leaves.each do |leaf_default, leaf_active|
            append_quadratic_leaf(leaf_default, leaf_active)
          end
          @current = p3
        end

        # Emit the control and endpoint of one quadratic approximation.
        def append_quadratic_leaf(cubic, active)
          control_x, control_y = quadratic_control(cubic)
          control = blended_point(
            control_x, control_y,
            active.map do |region, delta_cubic|
              delta_control_x, delta_control_y =
                quadratic_control(delta_cubic)
              [region, delta_control_x, delta_control_y]
            end
          )
          end_x, end_y = cubic[3]
          endpoint = blended_point(
            end_x, end_y,
            active.map do |region, delta_cubic|
              [region, delta_cubic[3][0], delta_cubic[3][1]]
            end
          )
          @contours.last << store_point(control, false)
          @contours.last << store_point(endpoint, true)
        end

        # Build the per-region delta cubics for a curve, dropping regions
        # whose delta is identically zero for this segment.
        def active_delta_cubics(origin, control1, control2, endpoint)
          points = [origin, control1, control2, endpoint]
          result = []
          @region_count.times do |region|
            deltas = points.map do |point|
              dx = point.dx[region] || 0.0
              dy = point.dy[region] || 0.0
              [dx, dy]
            end
            next if deltas.all? { |dx, dy| dx.zero? && dy.zero? }

            result << [region, deltas]
          end
          result
        end

        # Recursively subdivide the default cubic and its master deltas
        # until a single quadratic fits within tolerance for all of them.
        def subdivide(default_cubic, active, depth)
          error = cubic_error(default_cubic)
          unless error.zero?
            active.each do |pair|
              master = add_cubic(default_cubic, pair[1])
              master_error = cubic_error(master)
              error = master_error if master_error > error
            end
          end

          if error <= @tolerance || depth >= MAX_DEPTH
            return [[default_cubic, active]]
          end

          left, right = split_cubic(default_cubic)
          deltas_left = []
          deltas_right = []
          active.each do |region, delta_cubic|
            delta_left, delta_right = split_cubic(delta_cubic)
            deltas_left << [region, delta_left]
            deltas_right << [region, delta_right]
          end
          subdivide(left, deltas_left, depth + 1) +
            subdivide(right, deltas_right, depth + 1)
        end

        # Approximate the maximum distance between a cubic segment and its
        # single-quadratic approximation.
        def cubic_error(cubic)
          qx, qy = quadratic_control(cubic)
          p0x, p0y = cubic[0]
          p3x, p3y = cubic[3]
          max_error = 0.0

          SAMPLE_TS.each do |t|
            mt = 1.0 - t
            b0 = mt * mt * mt
            b1 = 3.0 * mt * mt * t
            b2 = 3.0 * mt * t * t
            b3 = t * t * t
            cx = (b0 * p0x) + (b1 * cubic[1][0]) + (b2 * cubic[2][0]) +
              (b3 * p3x)
            cy = (b0 * p0y) + (b1 * cubic[1][1]) + (b2 * cubic[2][1]) +
              (b3 * p3y)
            qx_at = (mt * mt * p0x) + (2.0 * mt * t * qx) + (t * t * p3x)
            qy_at = (mt * mt * p0y) + (2.0 * mt * t * qy) + (t * t * p3y)
            distance = Math.sqrt(((cx - qx_at)**2) + ((cy - qy_at)**2))
            max_error = distance if distance > max_error
          end
          max_error
        end

        # Quadratic control point for a cubic: 3/4 (P1 + P2) - 1/4 (P0 + P3).
        def quadratic_control(cubic)
          [
            (0.75 * (cubic[1][0] + cubic[2][0])) -
              (0.25 * (cubic[0][0] + cubic[3][0])),
            (0.75 * (cubic[1][1] + cubic[2][1])) -
              (0.25 * (cubic[0][1] + cubic[3][1])),
          ]
        end

        # De Casteljau split at t = 0.5.
        def split_cubic(cubic)
          p0, p1, p2, p3 = cubic
          q0 = midpoint_point(p0, p1)
          q1 = midpoint_point(p1, p2)
          q2 = midpoint_point(p2, p3)
          r0 = midpoint_point(q0, q1)
          r1 = midpoint_point(q1, q2)
          s = midpoint_point(r0, r1)
          [[p0, q0, r0, s], [s, r1, q2, p3]]
        end

        def midpoint_point(first, second)
          [
            (first[0] + second[0]) * 0.5,
            (first[1] + second[1]) * 0.5,
          ]
        end

        # Add a delta cubic to a default cubic.
        def add_cubic(default, delta)
          Array.new(4) do |index|
            [default[index][0] + delta[index][0],
             default[index][1] + delta[index][1]]
          end
        end

        # Build a float MasterPoint from the default path commands and their
        # per-region deltas.
        def master_point(command_index, x_key, y_key)
          command = @commands[command_index]
          dx = Array.new(@region_count, 0.0)
          dy = Array.new(@region_count, 0.0)
          @region_commands.each_with_index do |commands, region|
            next unless commands

            delta_command = commands[command_index]
            next unless delta_command

            dx[region] = delta_command[x_key].to_f
            dy[region] = delta_command[y_key].to_f
          end
          MasterPoint.new(x: command[x_key].to_f, y: command[y_key].to_f,
                          dx: dx, dy: dy)
        end

        # Vector [x, y] of a MasterPoint.
        def vector(point)
          [point.x, point.y]
        end

        # Store a point with rounded base and per-region deltas: each region
        # delta is round(base + delta) - round(base).
        def store_point(point, on_curve)
          base_x = point.x.round
          base_y = point.y.round
          x_deltas = Array.new(@region_count) do |region|
            (point.x + (point.dx[region] || 0.0)).round - base_x
          end
          y_deltas = Array.new(@region_count) do |region|
            (point.y + (point.dy[region] || 0.0)).round - base_y
          end
          StoredPoint.new(
            x: BlendedNumber.new(base_x, x_deltas),
            y: BlendedNumber.new(base_y, y_deltas),
            on_curve: on_curve,
          )
        end

        # Build a MasterPoint from an explicit base value plus active-region
        # deltas.
        def blended_point(x, y, active_deltas)
          dx = Array.new(@region_count, 0.0)
          dy = Array.new(@region_count, 0.0)
          active_deltas.each do |region, delta_x, delta_y|
            dx[region] = delta_x
            dy[region] = delta_y
          end
          MasterPoint.new(x: x, y: y, dx: dx, dy: dy)
        end

        # Flatten contours into the result arrays, dropping a final on-curve
        # point that repeats the contour's start (TrueType closes contours
        # implicitly).
        def finalize_outline
          xs = []
          ys = []
          on_curve = []
          end_pts = []
          x_deltas = Array.new(@region_count) { [] }
          y_deltas = Array.new(@region_count) { [] }

          @contours.each do |contour|
            next if contour.empty?

            points = contour.dup
            if points.length > 1 && duplicate_closing_point?(points.first,
                                                             points.last)
              points.pop
            end
            points.each do |point|
              xs << point.x.base
              ys << point.y.base
              on_curve << point.on_curve
              @region_count.times do |region|
                x_deltas[region] << point.x.deltas[region]
                y_deltas[region] << point.y.deltas[region]
              end
            end
            end_pts << (xs.length - 1)
          end

          Outline.new(
            x: xs, y: ys, on_curve: on_curve, end_pts: end_pts,
            x_deltas: x_deltas, y_deltas: y_deltas
          )
        end

        # Whether the last point repeats the first point of the contour
        # (base coordinates and every region delta equal).
        def duplicate_closing_point?(first, last)
          last.on_curve && first.x == last.x && first.y == last.y
        end
      end
    end
  end
end
