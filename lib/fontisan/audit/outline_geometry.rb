# frozen_string_literal: true

module Fontisan
  module Audit
    # Glyph outline geometry shared by the Fontspector outline-oriented
    # checks (wave 19): path building from glyf/CFF contours, the kurbo
    # `PathSeg` operations (area, bounding box, arclen, derivatives, debug
    # rendering), curve flattening and the overlap test used by
    # `overlaps_bit`.
    #
    # Segments are plain arrays:
    #   [:line,  x0, y0, x1, y1]
    #   [:quad,  x0, y0, cx, cy, x1, y1]
    #   [:cubic, x0, y0, c1x, c1y, c2x, c2y, x1, y1]
    # Coordinates are Floats holding integer font-unit values (glyf points,
    # truncated midpoints, rounded CFF coordinates).
    module OutlineGeometry
      # One closed contour: the MoveTo point plus its segments.
      Contour = Struct.new(:start_x, :start_y, :segments)

      # Flattening subdivision counts for the overlap test.
      QUAD_STEPS = 8
      CUBIC_STEPS = 16
      EPSILON = 1e-9
      OFFSET = 1e-4

      # Gauss-Legendre coefficients (kurbo common.rs).
      GL_8 = [
        [0.3626837833783620, -0.1834346424956498],
        [0.3626837833783620, 0.1834346424956498],
        [0.3137066458778873, -0.5255324099163290],
        [0.3137066458778873, 0.5255324099163290],
        [0.2223810344533745, -0.7966664774136267],
        [0.2223810344533745, 0.7966664774136267],
        [0.1012285362903763, -0.9602898564975363],
        [0.1012285362903763, 0.9602898564975363],
      ].freeze
      GL_8_HALF = [
        [0.3626837833783620, 0.1834346424956498],
        [0.3137066458778873, 0.5255324099163290],
        [0.2223810344533745, 0.7966664774136267],
        [0.1012285362903763, 0.9602898564975363],
      ].freeze
      GL_16_HALF = [
        [0.1894506104550685, 0.0950125098376374],
        [0.1826034150449236, 0.2816035507792589],
        [0.1691565193950025, 0.4580167776572274],
        [0.1495959888165767, 0.6178762444026438],
        [0.1246289712555339, 0.7554044083550030],
        [0.0951585116824928, 0.8656312023878318],
        [0.0622535239386479, 0.9445750230732326],
        [0.0271524594117541, 0.9894009349916499],
      ].freeze
      GL_24_HALF = [
        [0.1279381953467522, 0.0640568928626056],
        [0.1258374563468283, 0.1911188674736163],
        [0.1216704729278034, 0.3150426796961634],
        [0.1155056680537256, 0.4337935076260451],
        [0.1074442701159656, 0.5454214713888396],
        [0.0976186521041139, 0.6480936519369755],
        [0.0861901615319533, 0.7401241915785544],
        [0.0733464814110803, 0.8200019859739029],
        [0.0592985849154368, 0.8864155270044011],
        [0.0442774388174198, 0.9382745520027328],
        [0.0285313886289337, 0.9747285559713095],
        [0.0123412297999872, 0.9951872199970213],
      ].freeze

      module_function

      def glyph_count(font)
        maxp = font.has_table?("maxp") ? font.table("maxp") : nil
        maxp ? maxp.num_glyphs.to_i : 0
      rescue StandardError
        0
      end

      # Unicode mappings sorted by codepoint, ascending.
      def unicode_mappings(font)
        cmap = font.has_table?("cmap") ? font.table("cmap") : nil
        return [] unless cmap

        cmap.unicode_mappings.sort_by { |cp, _| cp }
      rescue StandardError
        []
      end

      # gid => codepoint; later (larger) codepoints win, matching Fontspector's
      # reverse charmap map over the ascending mapping stream.
      def reverse_codepoints(mappings)
        reverse = {}
        mappings.each { |cp, gid| reverse[gid] = cp }
        reverse
      end

      def name_with_codepoint(name, reverse, gid)
        cp = reverse[gid]
        cp ? format("%<name>s (U+%<cp>04X)", name: name, cp: cp) : name
      end

      # ── Outline extraction ──────────────────────────────────────────────

      # The contours of glyph +gid+ as {Contour} records. +extractor+ may be
      # a shared {OutlineExtractor} for glyf fonts; CFF fonts decode the
      # charstring directly (the extractor's charset lookups are quadratic
      # on large CID fonts).
      def contours(font, gid, extractor: nil)
        if font.has_table?("glyf")
          glyf_contours(font, gid, extractor)
        else
          cff_contours(font, gid)
        end
      rescue StandardError
        []
      end

      def glyf_contours(font, gid, extractor)
        extractor ||= OutlineExtractor.new(font)
        outline = extractor.extract(gid)
        return [] unless outline

        outline.contours.filter_map do |points|
          tuples = points.map { |pt| [pt[:x], pt[:y], pt[:on_curve]] }
          build_quad_contour(tuples)
        end
      end

      def cff_contours(font, gid)
        table = cff_table(font)
        return [] unless table

        charstring = table.charstring_for_glyph(gid)
        return [] unless charstring

        path = charstring.path
        return [] if path.nil? || path.empty?

        convert_cff_path(path).filter_map { |points| build_cubic_contour(points) }
      end

      def cff_table(font)
        if font.has_table?("CFF ")
          font.table("CFF ")
        elsif font.has_table?("CFF2")
          font.table("CFF2")
        end
      end

      # Mirrors OutlineExtractor#convert_cff_path_to_contours.
      def convert_cff_path(path)
        contours = []
        current = []
        path.each do |cmd|
          case cmd[:type]
          when :move_to
            contours << current unless current.empty?
            current = [[cmd[:x].round, cmd[:y].round, true]]
          when :line_to
            current << [cmd[:x].round, cmd[:y].round, true]
          when :curve_to
            current << [cmd[:x1].round, cmd[:y1].round, false]
            current << [cmd[:x2].round, cmd[:y2].round, false]
            current << [cmd[:x].round, cmd[:y].round, true]
          end
        end
        contours << current unless current.empty?
        contours
      end

      # Integer midpoint, truncating toward zero (read-fonts midpoint_i32).
      def midpoint_i32(a, b)
        sum = a + b
        sum >= 0 ? sum / 2 : -((-sum) / 2)
      end

      # TrueType contour (quadratic): read-fonts walk_contour.
      def build_quad_contour(points)
        len = points.length
        return nil if len.zero?

        first = points[0]
        if first[2]
          start = [first[0], first[1]]
          base = 1
          count = len - 1
        else
          last = points[len - 1]
          if last[2]
            start = [last[0], last[1]]
            base = 0
            count = len - 1
          else
            start = [midpoint_i32(last[0], first[0]),
                     midpoint_i32(last[1], first[1])]
            base = 0
            count = len
          end
        end

        segments = []
        cur = start
        pending = nil
        count.times do |k|
          p = points[(base + k) % len]
          if pending
            if p[2]
              segments << [:quad, cur[0].to_f, cur[1].to_f,
                           pending[0].to_f, pending[1].to_f, p[0].to_f, p[1].to_f]
              cur = [p[0], p[1]]
              pending = nil
            else
              mid = [midpoint_i32(pending[0], p[0]),
                     midpoint_i32(pending[1], p[1])]
              segments << [:quad, cur[0].to_f, cur[1].to_f,
                           pending[0].to_f, pending[1].to_f, mid[0].to_f, mid[1].to_f]
              cur = mid
              pending = p
            end
          elsif p[2]
            segments << [:line, cur[0].to_f, cur[1].to_f, p[0].to_f, p[1].to_f]
            cur = [p[0], p[1]]
          else
            pending = p
          end
        end

        if pending
          segments << [:quad, cur[0].to_f, cur[1].to_f,
                       pending[0].to_f, pending[1].to_f, start[0].to_f, start[1].to_f]
        elsif cur[0] != start[0] || cur[1] != start[1]
          segments << [:line, cur[0].to_f, cur[1].to_f, start[0].to_f, start[1].to_f]
        end

        Contour.new(start[0].to_f, start[1].to_f, segments)
      end

      # CFF/CFF2 contour (cubic): points are [x, y, on_curve] with the
      # move_to point first and off/off/on triples per curve.
      def build_cubic_contour(points)
        return nil if points.empty?
        return nil unless points[0][2]

        start = [points[0][0], points[0][1]]
        cur = start
        segments = []
        i = 1
        while i < points.length
          p = points[i]
          if p[2]
            segments << [:line, cur[0].to_f, cur[1].to_f, p[0].to_f, p[1].to_f]
            cur = [p[0], p[1]]
            i += 1
          elsif i + 1 < points.length && !points[i + 1][2] &&
              i + 2 < points.length && points[i + 2][2]
            c1 = points[i]
            c2 = points[i + 1]
            e = points[i + 2]
            segments << [:cubic, cur[0].to_f, cur[1].to_f,
                         c1[0].to_f, c1[1].to_f, c2[0].to_f, c2[1].to_f,
                         e[0].to_f, e[1].to_f]
            cur = [e[0], e[1]]
            i += 3
          else
            break
          end
        end
        if cur[0] != start[0] || cur[1] != start[1]
          segments << [:line, cur[0].to_f, cur[1].to_f, start[0].to_f, start[1].to_f]
        end

        Contour.new(start[0].to_f, start[1].to_f, segments)
      end

      # ── Segment accessors ──────────────────────────────────────────────

      def seg_endpoint(seg)
        case seg[0]
        when :line then [seg[3], seg[4]]
        when :quad then [seg[5], seg[6]]
        else [seg[7], seg[8]]
        end
      end

      def seg_startpoint(seg)
        [seg[1], seg[2]]
      end

      # Points visited by an alignment-miss pen: the move_to point then each
      # segment endpoint.
      def contour_points(contour)
        pts = [[contour.start_x, contour.start_y]]
        contour.segments.each { |seg| pts << seg_endpoint(seg) }
        pts
      end

      # ── kurbo PathSeg operations ───────────────────────────────────────

      def seg_eval(seg, t)
        case seg[0]
        when :line
          x0, y0, x1, y1 = seg[1..4]
          [x0 + (x1 - x0) * t, y0 + (y1 - y0) * t]
        when :quad
          x0, y0, px, py, x1, y1 = seg[1..6]
          mt = 1.0 - t
          vx = x0 * (mt * mt) + (px * (mt * 2.0) + x1 * t) * t
          vy = y0 * (mt * mt) + (py * (mt * 2.0) + y1 * t) * t
          [vx, vy]
        else
          x0, y0, ax, ay, bx, by, x1, y1 = seg[1..8]
          mt = 1.0 - t
          vx = x0 * (mt * mt * mt) +
            (ax * (mt * mt * 3.0) + (bx * (mt * 3.0) + x1 * t) * t) * t
          vy = y0 * (mt * mt * mt) +
            (ay * (mt * mt * 3.0) + (by * (mt * 3.0) + y1 * t) * t) * t
          [vx, vy]
        end
      end

      # ParamCurveDeriv::eval(t) as a [dx, dy] vector.
      def seg_deriv(seg, t)
        case seg[0]
        when :line
          [seg[3] - seg[1], seg[4] - seg[2]]
        when :quad
          x0, y0, px, py, x1, y1 = seg[1..6]
          ax = 2.0 * (px - x0)
          ay = 2.0 * (py - y0)
          bx = 2.0 * (x1 - px)
          by = 2.0 * (y1 - py)
          [ax + (bx - ax) * t, ay + (by - ay) * t]
        else
          x0, y0, ax, ay, bx, by, x1, y1 = seg[1..8]
          # CubicBez::deriv() is a QuadBez with p0=3(p1-p0), p1=3(p2-p1),
          # p2=3(p3-p2); evaluate at t.
          q0x = 3.0 * (ax - x0)
          q0y = 3.0 * (ay - y0)
          q1x = 3.0 * (bx - ax)
          q1y = 3.0 * (by - ay)
          q2x = 3.0 * (x1 - bx)
          q2y = 3.0 * (y1 - by)
          mt = 1.0 - t
          [(q0x * (mt * mt) + (q1x * (mt * 2.0) + q2x * t) * t),
           (q0y * (mt * mt) + (q1y * (mt * 2.0) + q2y * t) * t)]
        end
      end

      def seg_signed_area(seg)
        case seg[0]
        when :line
          x0, y0, x1, y1 = seg[1..4]
          (x0 * y1 - y0 * x1) * 0.5
        when :quad
          x0, y0, px, py, x1, y1 = seg[1..6]
          (x0 * (2.0 * py + y1) + 2.0 * px * (y1 - y0) -
            x1 * (y0 + 2.0 * py)) * (1.0 / 6.0)
        else
          x0, y0, ax, ay, bx, by, x1, y1 = seg[1..8]
          (x0 * (6.0 * ay + 3.0 * by + y1) +
            3.0 * (ax * (-2.0 * y0 + by + y1) -
                   bx * (y0 + ay - 2.0 * y1)) -
            x1 * (y0 + 3.0 * ay + 6.0 * by)) * (1.0 / 20.0)
        end
      end

      def contour_area(contour)
        contour.segments.sum { |seg| seg_signed_area(seg) }
      end

      # kurbo ParamCurveExtrema::bounding_box as [x0, y0, x1, y1].
      def seg_bbox(seg)
        case seg[0]
        when :line
          x0, y0, x1, y1 = seg[1..4]
          [[x0, x1].min, [y0, y1].min, [x0, x1].max, [y0, y1].max]
        when :quad
          x0, y0, px, py, x1, y1 = seg[1..6]
          bx0 = [x0, x1].min
          by0 = [y0, y1].min
          bx1 = [x0, x1].max
          by1 = [y0, y1].max
          quad_extrema(x0, px, x1).each do |t|
            ex, ey = seg_eval(seg, t)
            bx0 = [bx0, ex].min
            by0 = [by0, ey].min
            bx1 = [bx1, ex].max
            by1 = [by1, ey].max
          end
          quad_extrema(y0, py, y1).each do |t|
            ex, ey = seg_eval(seg, t)
            bx0 = [bx0, ex].min
            by0 = [by0, ey].min
            bx1 = [bx1, ex].max
            by1 = [by1, ey].max
          end
          [bx0, by0, bx1, by1]
        else
          x0, y0, ax, ay, bx, by, x1, y1 = seg[1..8]
          bx0 = [x0, x1].min
          by0 = [y0, y1].min
          bx1 = [x0, x1].max
          by1 = [y0, y1].max
          cubic_extrema(x0, ax, bx, x1).each do |t|
            ex, ey = seg_eval(seg, t)
            bx0 = [bx0, ex].min
            by0 = [by0, ey].min
            bx1 = [bx1, ex].max
            by1 = [by1, ey].max
          end
          cubic_extrema(y0, ay, by, y1).each do |t|
            ex, ey = seg_eval(seg, t)
            bx0 = [bx0, ex].min
            by0 = [by0, ey].min
            bx1 = [bx1, ex].max
            by1 = [by1, ey].max
          end
          [bx0, by0, bx1, by1]
        end
      end

      def quad_extrema(start, ctrl, finish)
        d0 = ctrl - start
        d1 = finish - ctrl
        dd = d1 - d0
        result = []
        unless dd.zero?
          t = -d0 / dd
          result << t if t > 0.0 && t < 1.0
        end
        result
      end

      def cubic_extrema(first, ctrl1, ctrl2, last)
        result = []
        [first, ctrl1, ctrl2, last]
        d0 = ctrl1 - first
        d1 = ctrl2 - ctrl1
        d2 = last - ctrl2
        a = d0 - 2.0 * d1 + d2
        b = 2.0 * (d1 - d0)
        c = d0
        solve_quadratic(c, b, a).each do |t|
          result << t if t > 0.0 && t < 1.0
        end
        result.sort
      end

      # Rust f64::copysign: magnitude of `value`, sign bit of `sign`.
      def copysign(value, sign)
        negative = sign.negative? || (sign.zero? && (1.0 / sign).negative?)
        negative ? -value.abs : value.abs
      end

      def solve_quadratic(const_term, linear, quadratic)
        result = []
        recip = 1.0 / quadratic
        sc0 = const_term * recip
        sc1 = linear * recip
        if !sc0.finite? || !sc1.finite?
          root = -const_term / linear
          if root.finite?
            result << root
          elsif const_term.zero? && linear.zero?
            result << 0.0
          end
          return result
        end
        arg = sc1 * sc1 - 4.0 * sc0
        root1 = if !arg.finite?
                  -sc1
                elsif arg.negative?
                  return result
                elsif arg.zero?
                  result << (-0.5 * sc1)
                  return result
                else
                  -0.5 * (sc1 + copysign(Math.sqrt(arg), sc1))
                end
        root2 = sc0 / root1
        if root2.finite?
          if root2 > root1
            result << root1
            result << root2
          else
            result << root2
            result << root1
          end
        else
          result << root1
        end
        result
      end

      def contour_bbox(contour)
        return [0.0, 0.0, 0.0, 0.0] if contour.segments.empty?

        bbox = nil
        contour.segments.each do |seg|
          bb = seg_bbox(seg)
          bbox = if bbox
                   [[bbox[0], bb[0]].min, [bbox[1], bb[1]].min,
                    [bbox[2], bb[2]].max, [bbox[3], bb[3]].max]
                 else
                   bb
                 end
        end
        bbox
      end

      # ── Arclength (kurbo ParamCurveArclen) ─────────────────────────────

      def seg_arclen(seg, accuracy)
        case seg[0]
        when :line
          x0, y0, x1, y1 = seg[1..4]
          hypot(x1 - x0, y1 - y0)
        when :quad
          quad_arclen(seg)
        else
          arclen_rec(seg, accuracy, 0)
        end
      end

      def hypot(x, y)
        Math.sqrt(x * x + y * y)
      end

      def quad_arclen(seg)
        x0, y0, px, py, x1, y1 = seg[1..6]
        d2x = x0 - 2.0 * px + x1
        d2y = y0 - 2.0 * py + y1
        a = d2x * d2x + d2y * d2y
        d1x = px - x0
        d1y = py - y0
        c = d1x * d1x + d1y * d1y
        if a < 5e-4 * c
          v0 = hypot(-0.492943519233745 * x0 + 0.430331482911935 * px +
                     0.0626120363218102 * x1,
                     -0.492943519233745 * y0 + 0.430331482911935 * py +
                     0.0626120363218102 * y1)
          v1 = hypot((x1 - x0) * 0.4444444444444444,
                     (y1 - y0) * 0.4444444444444444)
          v2 = hypot(-0.0626120363218102 * x0 - 0.430331482911935 * px +
                     0.492943519233745 * x1,
                     -0.0626120363218102 * y0 - 0.430331482911935 * py +
                     0.492943519233745 * y1)
          return v0 + v1 + v2
        end
        b = 2.0 * (d2x * d1x + d2y * d1y)
        sabc = Math.sqrt(a + b + c)
        a2 = a**-0.5
        a32 = a2 * a2 * a2
        c2 = 2.0 * Math.sqrt(c)
        ba_c2 = b * a2 + c2
        v0 = 0.25 * a2 * a2 * b * (2.0 * sabc - c2) + sabc
        if ba_c2 * a2 < 1e-13
          v0
        else
          v0 + 0.25 * a32 * (4.0 * c * a - b * b) *
            Math.log(((2.0 * a + b) * a2 + 2.0 * sabc) / ba_c2)
        end
      end

      def arclen_rec(seg, accuracy, depth)
        x0, y0, ax, ay, bx, by, x1, y1 = seg[1..8]
        d03x = x1 - x0
        d03y = y1 - y0
        d01x = ax - x0
        d01y = ay - y0
        d12x = bx - ax
        d12y = by - ay
        d23x = x1 - bx
        d23y = y1 - by
        lp_lc = hypot(d01x, d01y) + hypot(d12x, d12y) + hypot(d23x, d23y) -
          hypot(d03x, d03y)
        dd1x = d12x - d01x
        dd1y = d12y - d01y
        dd2x = d23x - d12x
        dd2y = d23y - d12y
        dmx = 0.25 * (d01x + d23x) + 0.5 * d12x
        dmy = 0.25 * (d01y + d23y) + 0.5 * d12y
        dm1x = 0.5 * (dd2x + dd1x)
        dm1y = 0.5 * (dd2y + dd1y)
        dm2x = 0.25 * (dd2x - dd1x)
        dm2y = 0.25 * (dd2y - dd1y)
        est = GL_8.sum do |_wi, xi|
          dx = dmx + dm1x * xi + dm2x * (xi * xi)
          dy = dmy + dm1y * xi + dm2y * (xi * xi)
          d_norm2 = dx * dx + dy * dy
          qx = dm1x + dm2x * (2.0 * xi)
          qy = dm1y + dm2y * (2.0 * xi)
          dd_norm2 = qx * qx + qy * qy
          dd_norm2 / d_norm2
        end
        est3 = est * est * est
        est_gauss8_error = [est3 * 2.5e-6, 3e-2].min * lp_lc
        if est_gauss8_error < accuracy
          return arclen_quadrature_core(GL_8_HALF, dmx, dmy, dm1x, dm1y,
                                        dm2x, dm2y)
        end

        est_gauss16_error = [est3 * est3 * 1.5e-11, 9e-3].min * lp_lc
        if est_gauss16_error < accuracy
          return arclen_quadrature_core(GL_16_HALF, dmx, dmy, dm1x, dm1y,
                                        dm2x, dm2y)
        end
        est_gauss24_error = [est3 * est3 * est3 * 3.5e-16, 3.5e-3].min * lp_lc
        if est_gauss24_error < accuracy || depth >= 20
          return arclen_quadrature_core(GL_24_HALF, dmx, dmy, dm1x, dm1y,
                                        dm2x, dm2y)
        end

        c0, c1 = cubic_subdivide(seg)
        arclen_rec(c0, accuracy * 0.5, depth + 1) +
          arclen_rec(c1, accuracy * 0.5, depth + 1)
      end

      # Note: kurbo clamps the error estimate with `.min(3e-2)` (not max);
      # arithmetic follows it exactly.
      def arclen_quadrature_core(coeffs, dmx, dmy, dm1x, dm1y, dm2x, dm2y)
        coeffs.sum do |wi, xi|
          dx = dmx + dm2x * (xi * xi)
          dy = dmy + dm2y * (xi * xi)
          dpx = hypot(dx + dm1x * xi, dy + dm1y * xi)
          dmx2 = hypot(dx - dm1x * xi, dy - dm1y * xi)
          (Math.sqrt(2.25) * wi) * (dpx + dmx2)
        end
      end

      def cubic_subdivide(seg)
        [cubic_subsegment(seg, 0.0, 0.5), cubic_subsegment(seg, 0.5, 1.0)]
      end

      def cubic_subsegment(seg, t_start, t_end)
        seg[1..8]
        p0 = seg_eval(seg, t_start)
        p3 = seg_eval(seg, t_end)
        d0 = seg_deriv(seg, t_start)
        d1 = seg_deriv(seg, t_end)
        scale = (t_end - t_start) * (1.0 / 3.0)
        p1 = [p0[0] + scale * d0[0], p0[1] + scale * d0[1]]
        p2 = [p3[0] - scale * d1[0], p3[1] - scale * d1[1]]
        [:cubic, p0[0], p0[1], p1[0], p1[1], p2[0], p2[1], p3[0], p3[1]]
      end

      def contour_perimeter(contour, accuracy)
        contour.segments.sum { |seg| seg_arclen(seg, accuracy) }
      end

      # ── PathSeg debug rendering (kurbo derives) ─────────────────────────

      def seg_debug(seg)
        case seg[0]
        when :line
          x0, y0, x1, y1 = seg[1..4]
          "Line(Line { p0: #{pt_debug(x0, y0)}, p1: #{pt_debug(x1, y1)} })"
        when :quad
          x0, y0, px, py, x1, y1 = seg[1..6]
          "Quad(QuadBez { p0: #{pt_debug(x0, y0)}, " \
            "p1: #{pt_debug(px, py)}, p2: #{pt_debug(x1, y1)} })"
        else
          x0, y0, ax, ay, bx, by, x1, y1 = seg[1..8]
          "Cubic(CubicBez { p0: #{pt_debug(x0, y0)}, " \
            "p1: #{pt_debug(ax, ay)}, p2: #{pt_debug(bx, by)}, " \
            "p3: #{pt_debug(x1, y1)} })"
        end
      end

      def pt_debug(x, y)
        "(#{f64_debug(x)}, #{f64_debug(y)})"
      end

      # Rust `{:?}` for f64 (shortest round-trip; integral values carry .0).
      def f64_debug(v)
        return "NaN" if v.nan?
        return v.positive? ? "inf" : "-inf" if v.infinite?

        if v == v.truncate && v.abs < 1e16
          "#{v.to_i}.0"
        elsif v == v.truncate
          "#{v.to_i}.0"
        else
          s = v.to_s
          if s.include?("e")
            mant, exp = s.split("e")
            mant = mant.delete_suffix(".0")
            sign = exp.start_with?("-") ? "-" : ""
            digits = exp.sub(/\A[+-]/, "").sub(/\A0+/, "")
            digits = "0" if digits.empty?
            "#{mant}e#{sign}#{digits}"
          elsif s.include?(".")
            s
          else
            "#{s}.0"
          end
        end
      end

      # Rust `{}` for f64 (shortest round-trip; integral values print as
      # integers).
      def f64_display(v)
        return "NaN" if v.nan?
        return v.positive? ? "inf" : "-inf" if v.infinite?

        if v == v.truncate && v.abs < 1e16
          v.to_i.to_s
        else
          s = v.to_s
          if s.include?("e")
            mant, exp = s.split("e")
            mant = mant.delete_suffix(".0")
            sign = exp.start_with?("-") ? "-" : ""
            digits = exp.sub(/\A[+-]/, "").sub(/\A0+/, "")
            digits = "0" if digits.empty?
            "#{mant}e#{sign}#{digits}"
          else
            s
          end
        end
      end

      # Rust `{:.2}` (round half to even), as Ruby's sprintf.
      def f64_fixed2(v)
        format("%.2f", v)
      end

      # Fixed 8-decimal angle text with trailing zeros trimmed. Rounding at
      # 8 decimals keeps the output identical across libm implementations
      # (macOS and glibc differ in the last bit of acos/atan2).
      def f64_degrees(v)
        s = format("%.8f", v).sub(/0+\z/, "").delete_suffix(".")
        s == "-0" ? "0" : s
      end

      # ── Flattening and overlap detection ───────────────────────────────

      # The contour as a closed polyline [[x, y], ...] (first == last).
      def flatten_contour(contour)
        pts = [[contour.start_x, contour.start_y]]
        contour.segments.each do |seg|
          p0 = seg_startpoint(seg)
          case seg[0]
          when :line
            pts << seg_endpoint(seg)
          when :quad
            cx, cy, x1, y1 = seg[3..6]
            px, py = p0
            (1..QUAD_STEPS).each do |i|
              t = i.to_f / QUAD_STEPS
              mt = 1.0 - t
              pts << [mt * mt * px + 2.0 * mt * t * cx + t * t * x1,
                      mt * mt * py + 2.0 * mt * t * cy + t * t * y1]
            end
          else
            ax, ay, bx, by, x1, y1 = seg[3..8]
            px, py = p0
            (1..CUBIC_STEPS).each do |i|
              t = i.to_f / CUBIC_STEPS
              mt = 1.0 - t
              mt3 = mt * mt * mt
              t3 = t * t * t
              pts << [mt3 * px + 3.0 * mt * mt * t * ax +
                3.0 * mt * t * t * bx + t3 * x1,
                      mt3 * py + 3.0 * mt * mt * t * ay +
                        3.0 * mt * t * t * by + t3 * y1]
            end
          end
        end
        if pts[-1] == pts[0]
          pts
        else
          pts << pts[0]
        end
      end

      # The polygon signed area (shoelace).
      def polygon_area(poly)
        s = 0.0
        (poly.length - 1).times do |i|
          x1, y1 = poly[i]
          x2, y2 = poly[i + 1]
          s += x1 * y2 - x2 * y1
        end
        s / 2.0
      end

      def orient(a, b, c)
        (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
      end

      def point_in_polygon_winding(point, poly)
        px, py = point
        wn = 0
        (poly.length - 1).times do |i|
          x1, y1 = poly[i]
          x2, y2 = poly[i + 1]
          if y1 <= py
            if y2 > py && ((x2 - x1) * (py - y1) - (y2 - y1) * (px - x1)).positive?
              wn += 1
            end
          elsif y2 <= py && ((x2 - x1) * (py - y1) - (y2 - y1) * (px - x1)).negative?
            wn -= 1
          end
        end
        wn
      end

      # Whether the glyph outline has a region whose winding number is even
      # and non-zero, i.e. nonzero and even-odd fills differ (the Fontspector
      # `overlaps_bit` criterion). Polylines are flattened; edges are split
      # at intersections and each piece sampled on both sides.
      def glyph_overlaps?(contours)
        polys = []
        contours.each do |contour|
          poly = flatten_contour(contour)
          next if poly.length < 4
          next if polygon_area(poly).zero?

          polys << poly
        end
        return false if polys.empty?

        crossed, splits = gather_crossings(polys)
        return sample_even_winding?(polys, splits, true) if crossed

        # Non-crossing contours: each contour's boundary has a constant
        # winding on its inside/outside, so one edge per contour suffices.
        polys.each do |poly|
          a = poly[0]
          b = poly[1]
          next unless edge_sample_hits_even?(poly, a, b, polys)

          return true
        end
        false
      end

      def edge_sample_hits_even?(_poly, start, finish, polys)
        dx = finish[0] - start[0]
        dy = finish[1] - start[1]
        ln = hypot(dx, dy)
        return false if ln.zero?

        nx = -dy / ln
        ny = dx / ln
        mx = (start[0] + finish[0]) / 2.0
        my = (start[1] + finish[1]) / 2.0
        [1.0, -1.0].each do |sgn|
          w = winding_over_polys(
            [mx + sgn * OFFSET * nx, my + sgn * OFFSET * ny], polys
          )
          return true if w != 0 && w.even?
        end
        false
      end

      def winding_over_polys(point, polys)
        polys.sum { |poly| point_in_polygon_winding(point, poly) }
      end

      # Returns [crossed, splits] where splits["ci:ei"] = [t...].
      def gather_crossings(polys)
        edges = []
        splits = Hash.new { |h, k| h[k] = [] }
        polys.each_with_index do |poly, ci|
          n = poly.length - 1
          n.times do |ei|
            a = poly[ei]
            b = poly[ei + 1]
            edges << [[a[0], b[0]].min, [a[0], b[0]].max,
                      [a[1], b[1]].min, [a[1], b[1]].max, ci, ei, n, a, b]
          end
        end
        edges.sort_by! { |e| [e[0], e[4], e[5]] }
        crossed = false
        m = edges.length
        m.times do |i|
          _, x1, y0, y1, ci, ei, _, a, b = edges[i]
          (i + 1...m).each do |j|
            ex0, _, ey0, ey1, cj, ej, nj, c, d = edges[j]
            break if ex0 > x1
            next if ey1 < y0 || y1 < ey0
            if ci == cj && (ej == ei + 1 || (ei.zero? && ej == nj - 1))
              next
            end

            hit = false
            o1 = orient(a, b, c)
            o2 = orient(a, b, d)
            o3 = orient(c, d, a)
            o4 = orient(c, d, b)
            if ((o1.positive? && o2.negative?) || (o1.negative? && o2.positive?)) &&
                ((o3.positive? && o4.negative?) || (o3.negative? && o4.positive?))
              rx = b[0] - a[0]
              ry = b[1] - a[1]
              sx = d[0] - c[0]
              sy = d[1] - c[1]
              denom = rx * sy - ry * sx
              if denom != 0.0
                t = ((c[0] - a[0]) * sy - (c[1] - a[1]) * sx) / denom
                u = ((c[0] - a[0]) * ry - (c[1] - a[1]) * rx) / denom
                add_split(splits, ci, ei, t)
                add_split(splits, cj, ej, u)
              end
              hit = true
            elsif o1.zero? && o2.zero? && o3.zero? && o4.zero?
              rx = b[0] - a[0]
              ry = b[1] - a[1]
              rr = rx * rx + ry * ry
              if rr > 0.0
                [c, d].each do |p|
                  tt = ((p[0] - a[0]) * rx + (p[1] - a[1]) * ry) / rr
                  splits["#{ci}:#{ei}"] << tt if tt > 0.0 && tt < 1.0
                end
              end
              sx = d[0] - c[0]
              sy = d[1] - c[1]
              ss = sx * sx + sy * sy
              if ss > 0.0
                [a, b].each do |p|
                  uu = ((p[0] - c[0]) * sx + (p[1] - c[1]) * sy) / ss
                  splits["#{cj}:#{ej}"] << uu if uu > 0.0 && uu < 1.0
                end
              end
              if rx.abs >= ry.abs
                lo1, hi1 = [a[0], b[0]].minmax
                lo2, hi2 = [c[0], d[0]].minmax
              else
                lo1, hi1 = [a[1], b[1]].minmax
                lo2, hi2 = [c[1], d[1]].minmax
              end
              hit = [hi1, hi2].min > [lo1, lo2].max + EPSILON
            end
            crossed = true if hit
          end
        end
        [crossed, splits]
      end

      def add_split(splits, contour_index, edge_index, value)
        key = "#{contour_index}:#{edge_index}"
        [value, value - 1e-7, value + 1e-7].each do |val|
          splits[key] << val.clamp(0.0, 1.0)
        end
      end

      def sample_even_winding?(polys, splits, _crossed)
        splits.each do |key, ts|
          ci, ei = key.split(":").map(&:to_i)
          poly = polys[ci]
          a = poly[ei]
          b = poly[ei + 1]
          dx = b[0] - a[0]
          dy = b[1] - a[1]
          ln = hypot(dx, dy)
          next if ln.zero?

          nx = -dy / ln
          ny = dx / ln
          all_t = ([0.0, 1.0] + ts.map { |t| t.clamp(0.0, 1.0) }).sort
          (all_t.length - 1).times do |k|
            t0 = all_t[k]
            t1 = all_t[k + 1]
            next if t1 - t0 < 1e-9

            tm = (t0 + t1) / 2.0
            px = a[0] + dx * tm
            py = a[1] + dy * tm
            [1.0, -1.0].each do |sgn|
              w = winding_over_polys(
                [px + sgn * OFFSET * nx, py + sgn * OFFSET * ny], polys
              )
              return true if w != 0 && w.even?
            end
          end
        end
        # Sample one edge of every contour: contours untouched by any split
        # still need their inside/outside winding tested.
        polys.each do |poly|
          return true if edge_sample_hits_even?(poly, poly[0], poly[1], polys)
        end
        false
      end

      # ── Wave 20 outline commands and italic-angle geometry ─────────────

      # Convert a GlyphOutline into [move_to, line_to, quad_to, curve_to,
      # close] commands with f32 coordinates.
      def outline_commands(outline, cubic:)
        commands = []
        outline.contours.each do |contour|
          commands.concat(contour_commands(contour, cubic))
        end
        commands
      end

      def contour_commands(contour, cubic)
        return [] if contour.empty?

        points = contour.map do |point|
          [
            FontspectorUtil.f32(point[:x]),
            FontspectorUtil.f32(point[:y]),
            point[:on_curve] ? true : false,
          ]
        end
        len = points.length
        first = points[0]
        if first[2]
          start = first
          base = 1
          count = len - 1
        else
          last = points[-1]
          if cubic
            if last[2]
              start = last
              base = 0
              count = len - 1
            else
              start = midpoint(last, first)
              base = 0
              count = len
            end
          elsif last[2]
            start = last
            base = 0
            count = len - 1
          else
            start = midpoint(last, first)
            base = 0
            count = len
          end
        end

        commands = [[:move_to, start[0], start[1]]]
        state = nil
        count.times do |offset|
          point = points[(base + offset) % len]
          state = emit_point(state, point, cubic, commands)
          return [] if state == :invalid
        end
        unless state.nil?
          start_on = [start[0], start[1], true]
          state = emit_point(state, start_on, cubic, commands)
          return [] if state == :invalid
        end
        commands << [:close_path]
        commands
      end

      def midpoint(a, b)
        [
          FontspectorUtil.f32((a[0] + b[0]) / 2.0),
          FontspectorUtil.f32((a[1] + b[1]) / 2.0),
        ]
      end

      def off_kind(cubic)
        cubic ? :cubic : :quad
      end

      def emit_point(state, point, cubic, commands)
        on = point[2]
        kind = on ? :on : off_kind(cubic)
        if state.nil?
          if kind == :quad
            [:quad, point]
          elsif kind == :cubic
            [:cubic, point]
          else
            commands << [:line_to, point[0], point[1]]
            nil
          end
        elsif state[0] == :quad
          control = state[1]
          if kind == :quad
            implied = midpoint(control, point)
            commands << [:quad_to, control[0], control[1], implied[0], implied[1]]
            [:quad, point]
          elsif kind == :cubic
            :invalid
          else
            commands << [:quad_to, control[0], control[1], point[0], point[1]]
            nil
          end
        elsif state[0] == :cubic
          if kind == :cubic
            [:two_cubics, state[1], point]
          else
            :invalid
          end
        else
          c0 = state[1]
          c1 = state[2]
          if kind == :quad
            :invalid
          elsif kind == :cubic
            implied = midpoint(c1, point)
            commands << [:curve_to, c0[0], c0[1], c1[0], c1[1], implied[0], implied[1]]
            [:cubic, point]
          else
            commands << [:curve_to, c0[0], c0[1], c1[0], c1[1], point[0], point[1]]
            nil
          end
        end
      end

      # Convert commands into kurbo-style segments.
      def segments(commands)
        result = []
        current = nil
        start = nil
        commands.each do |command|
          case command[0]
          when :move_to
            start = [command[1], command[2]]
            current = start
          when :line_to
            point = [command[1], command[2]]
            result << [:line, *current, *point]
            current = point
          when :quad_to
            control = [command[1], command[2]]
            point = [command[3], command[4]]
            result << [:quad, *current, *control, *point]
            current = point
          when :curve_to
            c1 = [command[1], command[2]]
            c2 = [command[3], command[4]]
            point = [command[5], command[6]]
            result << [:cubic, *current, *c1, *c2, *point]
            current = point
          when :close_path
            if current && start && current != start
              result << [:line, *current, *start]
            end
          end
        end
        result
      end

      # XDeltaPen: horizontal delta between the highest and lowest point.
      def x_delta(commands)
        highest = nil
        lowest = nil
        update = lambda do |x, y|
          if highest.nil? || y > highest[1]
            highest = [x, y]
          end
          if lowest.nil? || y < lowest[1]
            lowest = [x, y]
          end
        end
        commands.each do |command|
          case command[0]
          when :move_to, :line_to
            update.call(command[1], command[2])
          when :quad_to
            update.call(command[1], command[2])
            update.call(command[3], command[4])
          when :curve_to
            update.call(command[1], command[2])
            update.call(command[3], command[4])
            update.call(command[5], command[6])
          end
        end
        return 0.0 if highest.nil? || lowest.nil?

        FontspectorUtil.f32(highest[0] - lowest[0])
      end

      # kurbo's `Line::eval` x from a horizontal probe line.
      def x_leftmost_intersection(segments, y, xmin, xmax)
        y_adjust = 0.0
        while y_adjust < 20.0
          line_y = FontspectorUtil.f32(y + y_adjust)
          x0 = FontspectorUtil.f32(xmin - 100.0)
          x1 = FontspectorUtil.f32(xmax + 100.0)
          segments.each do |segment|
            x = segment_x_intersection(segment, line_y, x0, x1)
            return FontspectorUtil.f32(x) if x
          end
          y_adjust = FontspectorUtil.f32(y_adjust + 2.0)
        end
        nil
      end

      def segment_x_intersection(segment, line_y, x0, x1)
        dx = x1 - x0
        dy = 0.0
        case segment[0]
        when :line
          lx0, ly0, lx1, ly1 = segment[1..4]
          det = dx * (ly1 - ly0) - dy * (lx1 - lx0)
          return nil if det.abs < EPSILON

          t = (dx * (line_y - ly0) - dy * (x0 - lx0)) / det
          return nil unless t >= -EPSILON && t <= 1.0 + EPSILON

          u = ((lx0 - x0) * (ly1 - ly0) - (ly0 - line_y) * (lx1 - lx0)) / det
          return nil unless u >= 0.0 && u <= 1.0

          x0 + u * dx
        when :quad
          x_minus, y_minus, cx, cy, x_plus, y_plus = segment[1..7]
          px0 = x_minus
          px1 = 2.0 * cx - 2.0 * x_minus
          px2 = x_plus - 2.0 * cx + x_minus
          py0 = y_minus
          py1 = 2.0 * cy - 2.0 * y_minus
          py2 = y_plus - 2.0 * cy + y_minus
          c0 = dy * (px0 - x0) - dx * (py0 - line_y)
          c1 = dy * px1 - dx * py1
          c2 = dy * px2 - dx * py2
          invlen2 = 1.0 / (dx * dx + dy * dy)
          solve_quadratic(c0, c1, c2).each do |t|
            next unless t >= -EPSILON && t <= 1.0 + EPSILON

            x = px0 + t * px1 + t * t * px2
            y = py0 + t * py1 + t * t * py2
            u = ((x - x0) * dx + (y - line_y) * dy) * invlen2
            return x0 + u * dx if u >= 0.0 && u <= 1.0
          end
          nil
        when :cubic
          x0c, y0c, c1x, c1y, c2x, c2y, x3, y3 = segment[1..9]
          px0 = x0c
          px1 = 3.0 * c1x - 3.0 * x0c
          px2 = 3.0 * c2x - 6.0 * c1x + 3.0 * x0c
          px3 = x3 - 3.0 * c2x + 3.0 * c1x - x0c
          py0 = y0c
          py1 = 3.0 * c1y - 3.0 * y0c
          py2 = 3.0 * c2y - 6.0 * c1y + 3.0 * y0c
          py3 = y3 - 3.0 * c2y + 3.0 * c1y - y0c
          c0 = dy * (px0 - x0) - dx * (py0 - line_y)
          c1 = dy * px1 - dx * py1
          c2 = dy * px2 - dx * py2
          c3 = dy * px3 - dx * py3
          invlen2 = 1.0 / (dx * dx + dy * dy)
          solve_cubic(c0, c1, c2, c3).each do |t|
            next unless t >= -EPSILON && t <= 1.0 + EPSILON

            x = px0 + t * px1 + t * t * px2 + t * t * t * px3
            y = py0 + t * py1 + t * t * py2 + t * t * t * py3
            u = ((x - x0) * dx + (y - line_y) * dy) * invlen2
            return x0 + u * dx if u >= 0.0 && u <= 1.0
          end
          nil
        end
      end

      def safe_sqrt(value)
        value.negative? ? Float::NAN : Math.sqrt(value)
      end

      # kurbo's solve_cubic.
      def solve_cubic(c0, c1, c2, c3) # rubocop:disable Naming/MethodParameterName
        result = []
        c3_recip = 1.0 / c3
        onethird = 1.0 / 3.0
        scaled_c2 = c2 * (onethird * c3_recip)
        scaled_c1 = c1 * (onethird * c3_recip)
        scaled_c0 = c0 * c3_recip
        if !(scaled_c0.finite? && scaled_c1.finite? && scaled_c2.finite?)
          return solve_quadratic(c0, c1, c2)
        end

        c0 = scaled_c0
        c1 = scaled_c1
        c2 = scaled_c2
        d0 = (-c2) * c2 + c1
        d1 = (-c1) * c2 + c0
        d2 = c2 * c0 - c1 * c1
        d = 4.0 * d0 * d2 - d1 * d1
        de = (-2.0 * c2) * d0 + d1
        if d < 0.0
          sq = safe_sqrt(-0.25 * d)
          r = -0.5 * de
          t1 = Math.cbrt(r + sq) + Math.cbrt(r - sq)
          result << (t1 - c2)
        elsif d.zero?
          t1 = copysign(safe_sqrt(-d0), de)
          result << (t1 - c2)
          result << (-2.0 * t1 - c2)
        else
          th = Math.atan2(safe_sqrt(d), -de) * onethird
          th_sin = Math.sin(th)
          th_cos = Math.cos(th)
          r0 = th_cos
          ss3 = th_sin * Math.sqrt(3.0)
          r1 = 0.5 * (-th_cos + ss3)
          r2 = 0.5 * (-th_cos - ss3)
          t = 2.0 * safe_sqrt(-d0)
          result << (t * r0 - c2)
          result << (t * r1 - c2)
          result << (t * r2 - c2)
        end
        result
      end

      # The italic angle Fontspector computes from a glyph outline.
      def italic_angle_from_outline(outline, cubic:)
        commands = outline_commands(outline, cubic: cubic)
        segs = segments(commands)
        bounds = bounds_of_outline(outline)
        return nil if segs.empty? || bounds.nil?

        y_min = bounds[1]
        y_max = bounds[3]
        x_min = bounds[0]
        x_max = bounds[2]
        span = FontspectorUtil.f32(y_max - y_min)
        y_bottom = FontspectorUtil.f32(y_min + FontspectorUtil.f32(span * FontspectorUtil.f32(0.2)))
        y_top = FontspectorUtil.f32(y_min + FontspectorUtil.f32(span * FontspectorUtil.f32(0.8)))
        bottom = x_leftmost_intersection(segs, y_bottom, x_min, x_max)
        return nil if bottom.nil?

        top = x_leftmost_intersection(segs, y_top, x_min, x_max)
        return nil if top.nil?

        x_d = FontspectorUtil.f32(top - bottom)
        y_d = FontspectorUtil.f32(y_top - y_bottom)
        angle = FontspectorUtil.f32(Math.atan2(x_d, y_d)) *
          FontspectorUtil.f32(180.0 / Math::PI)
        FontspectorUtil.f32(-angle)
      end

      # Bounds from the glyph outline's points: [x_min, y_min, x_max, y_max].
      def bounds_of_outline(outline)
        points = outline.points || outline.contours.flatten(1)
        return nil if points.empty?

        xs = points.map { |point| FontspectorUtil.f32(point[:x]) }
        ys = points.map { |point| FontspectorUtil.f32(point[:y]) }
        [xs.min, ys.min, xs.max, ys.max]
      end
    end
  end
end
