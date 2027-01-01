# frozen_string_literal: true

module Fontisan
  module Face
    # What the font menus say about a face: its format, its classification and
    # its PANOSE numbers.
    #
    # Mirrors DesignCraft `crates/fonts/src/kind.rs` and fontisan-rs
    # `sfnt::kind` (commit f141dd47 / #81).
    module Kind
      # The font formats, as lowercase names in JSON documents.
      FORMATS = {
        color: "color",
        variable: "variable",
        opentype: "opentype",
        truetype: "truetype",
      }.freeze

      # The classes the font menus filter by, in the Filters menu's order.
      CLASSES = %w[serif slab_serif sans_serif script monospaced decorative symbol other].freeze

      # A face's format, class and PANOSE numbers.
      # rubocop:disable Lint/StructNewOverride -- `class` is the JSON field name.
      Info = Struct.new(:format, :class, :panose, keyword_init: true)
      # rubocop:enable Lint/StructNewOverride

      module_function

      # The format the table tags imply: colour tables win over `fvar`, which
      # wins over CFF/CFF2 outlines, else TrueType.
      #
      # @param font [Fontisan::SfntFont]
      # @return [String] "color", "variable", "opentype" or "truetype"
      def format_from_tags(font)
        if ["COLR", "SVG ", "CBDT", "sbix"].any? { |tag| font.has_table?(tag) }
          "color"
        elsif font.has_table?("fvar")
          "variable"
        elsif font.has_table?("CFF ") || font.has_table?("CFF2")
          "opentype"
        else
          "truetype"
        end
      end

      # Read a face's kind from its tables; +family+ helps classify fonts whose
      # tables say nothing.
      #
      # @param font [Fontisan::SfntFont]
      # @param family [String]
      # @return [Info]
      def read(font, family)
        os2 = table(font, "OS/2")
        panose = panose_of(os2)
        ibm = os2 ? ((os2.s_family_class.to_i & 0xFFFF) >> 8) : 0
        post = table(font, "post")
        fixed = !post.nil? && post.is_fixed_pitch.to_i != 0
        Info.new(
          format: format_from_tags(font),
          class: classify(panose, ibm, fixed, family),
          panose: panose,
        )
      end

      # The class from PANOSE (family kind, serif style, proportion), else the
      # IBM family class in OS/2, else the family name.
      #
      # @param panose [Array<Integer>] 10 PANOSE bytes
      # @param ibm_class [Integer] OS/2 sFamilyClass high byte
      # @param fixed_pitch [Boolean] post.isFixedPitch != 0
      # @param family [String]
      # @return [String] one of {CLASSES}
      def classify(panose, ibm_class, fixed_pitch, family)
        name = family.to_s.downcase
        named = ->(words) { words.any? { |w| name.include?(w) } }
        return "monospaced" if fixed_pitch ||
          (panose[0] == 2 && panose[3] == 9) ||
          named.call(["mono", "courier", " code"])

        case panose[0]
        when 3 then return "script"
        when 4 then return "decorative"
        when 5 then return "symbol"
        when 2
          case panose[1]
          when 6 then return "slab_serif"
          when 2..10 then return "serif"
          when 11..15 then return "sans_serif"
          end
        end

        case ibm_class
        when 1, 2, 3, 7 then "serif"
        when 4, 5 then "slab_serif"
        when 8 then "sans_serif"
        when 9 then "decorative"
        when 10 then "script"
        when 12 then "symbol"
        else
          if named.call(["slab"]) then "slab_serif"
          elsif named.call(["sans", "grotesk", "grotesque", "gothic", "helvetica", "arial"]) then "sans_serif"
          elsif named.call(["script", "hand", "brush"]) then "script"
          elsif named.call(["serif"]) then "serif"
          else "other"
          end
        end
      end

      # How unlike two faces look by their PANOSE numbers (0 = alike),
      # counting only the digits both fonts set; nil when they share none.
      #
      # @param a [Array<Integer>]
      # @param b [Array<Integer>]
      # @return [Integer, nil]
      def panose_distance(a, b)
        pairs = a.zip(b).drop(1).select { |x, y| x.to_i > 1 && y.to_i > 1 }
        return nil if pairs.empty?

        pairs.sum { |x, y| (x.to_i - y.to_i).abs } * 9 / pairs.length
      end

      # The PANOSE classification bytes of a face, all zero when it has none.
      #
      # @param font [Fontisan::SfntFont]
      # @return [Array<Integer>]
      def panose_of_font(font)
        panose_of(table(font, "OS/2"))
      end

      # The face's kind, falling back to the serifs of its `l` (else `I`)
      # outline when the tables and the family name say nothing.
      #
      # @param font [Fontisan::SfntFont]
      # @return [Info]
      def kind(font)
        names = Names.read(font)
        family = names ? names.family : ""
        info = read(font, family)
        if info[:class] == "other"
          serifs = has_serifs?(font)
          info[:class] = serifs ? "serif" : "sans_serif" unless serifs.nil?
        end
        info
      end

      # @api private
      def table(font, tag)
        return nil unless font.has_table?(tag)

        font.table(tag)
      rescue StandardError
        nil
      end

      # @api private
      def panose_of(os2)
        panose = os2.respond_to?(:panose) ? os2.panose : nil
        return Array.new(10, 0) unless panose

        values = panose.to_a.map(&:to_i)
        (values + Array.new([10 - values.length, 0].max, 0)).first(10)
      end

      # Does the face's "l" (else "I") have serifs: much wider at its foot than
      # mid-stem? nil when it has neither letter or no usable outline.
      #
      # @param font [Fontisan::SfntFont]
      # @return [Boolean, nil]
      def has_serifs?(font)
        gid = ["l", "I"].filter_map { |c| glyph_for(font, c) }.find { |g| g != 0 }
        return nil unless gid

        contours = glyph_contours(font, gid)
        return nil unless contours

        edges = flatten_contours(contours)
        return nil unless edges && !edges.empty?

        edges.flat_map { |a, b| [a[0], b[0]] }
        ys = edges.flat_map { |a, b| [a[1], b[1]] }
        ymin = ys.min
        ymax = ys.max
        height = ymax - ymin
        return nil unless height.finite? && height > 1.0

        width_at = lambda do |y|
          cuts = edges.filter_map do |a, b|
            next unless (a[1] <= y && y < b[1]) || (b[1] <= y && y < a[1])

            a[0] + ((y - a[1]) * (b[0] - a[0]) / (b[1] - a[1]))
          end
          next nil if cuts.empty?

          lo = cuts.min
          hi = cuts.max
          hi > lo ? hi - lo : nil
        end
        foot = width_at.call(ymin + (height * 0.02))
        stem = width_at.call(ymin + (height * 0.5))
        return nil if foot.nil? || stem.nil?

        foot > stem * 1.6
      end

      # @api private
      def glyph_for(font, char)
        cmap = table(font, "cmap")
        return 0 unless cmap

        cmap.unicode_mappings[char.ord].to_i
      rescue StandardError
        0
      end

      # Contours as [{points: [{x:, y:, on_curve:}], cubic: bool}] for a glyf
      # simple glyph. nil when the glyph cannot be read here.
      #
      # @api private
      def glyph_contours(font, gid)
        return nil unless font.has_table?("glyf") && font.has_table?("loca")

        accessor = GlyphAccessor.new(font)
        glyph = accessor.glyph_for_id(gid)
        return nil unless glyph

        if glyph.respond_to?(:points_for_contour) && glyph.respond_to?(:num_contours)
          contours = Array.new(glyph.num_contours) do |ci|
            points = glyph.points_for_contour(ci).map do |p|
              { x: p[:x].to_f, y: p[:y].to_f, on_curve: p[:on_curve] }
            end
            { points: points, cubic: false }
          end
          return contours
        end
        nil
      rescue StandardError
        nil
      end

      # @api private
      MAX_EDGES = 1 << 20

      def push_edge(edges, from, dest)
        return nil if edges.length >= MAX_EDGES

        edges << [from, dest]
        true
      end

      def quad_at(from, control, dest, fraction)
        u = 1.0 - fraction
        [u * u * from[0] + 2.0 * u * fraction * control[0] + fraction * fraction * dest[0],
         u * u * from[1] + 2.0 * u * fraction * control[1] + fraction * fraction * dest[1]]
      end

      def cubic_at(from, ctrl1, ctrl2, dest, fraction)
        u = 1.0 - fraction
        [
          u * u * u * from[0] + 3.0 * u * u * fraction * ctrl1[0] +
            3.0 * u * fraction * fraction * ctrl2[0] + fraction * fraction * fraction * dest[0],
          u * u * u * from[1] + 3.0 * u * u * fraction * ctrl1[1] +
            3.0 * u * fraction * fraction * ctrl2[1] + fraction * fraction * fraction * dest[1],
        ]
      end

      def push_quad(edges, from, control, dest)
        steps = 8
        prev = from
        (1..steps).each do |step|
          fraction = step / steps.to_f
          nxt = quad_at(from, control, dest, fraction)
          return nil unless push_edge(edges, prev, nxt)

          prev = nxt
        end
        true
      end

      def push_cubic(edges, from, ctrl1, ctrl2, dest)
        steps = 8
        prev = from
        (1..steps).each do |step|
          fraction = step / steps.to_f
          nxt = cubic_at(from, ctrl1, ctrl2, dest, fraction)
          return nil unless push_edge(edges, prev, nxt)

          prev = nxt
        end
        true
      end

      # Flatten decoded contours into line segments (quadratic curves sampled
      # at a fixed subdivision of 8, as fontisan-rs).
      #
      # @api private
      def flatten_contours(contours)
        edges = []
        contours.each do |contour|
          points = contour[:points]
          next if points.length < 2

          pt = ->(point) { [point[:x].to_f, point[:y].to_f] }
          if contour[:cubic]
            cur = pt.call(points[0])
            i = 1
            while i < points.length
              p = points[i]
              if p[:on_curve]
                return nil unless push_edge(edges, cur, pt.call(p))

                cur = pt.call(p)
                i += 1
              elsif i + 2 < points.length
                c1 = pt.call(points[i])
                c2 = pt.call(points[i + 1])
                en = pt.call(points[i + 2])
                return nil unless push_cubic(edges, cur, c1, c2, en)

                cur = en
                i += 3
              else
                break
              end
            end
          else
            n = points.length
            at = ->(idx) { pt.call(points[idx % n]) }
            is_on = ->(idx) { points[idx % n][:on_curve] }
            first_on = (0...n).find { |idx| is_on.call(idx) }
            unless first_on
              last = at.call(n - 1)
              mid = [(last[0] + at.call(0)[0]) / 2.0, (last[1] + at.call(0)[1]) / 2.0]
              cur = mid
              n.times do |k|
                ctrl = at.call(k)
                next_mid = if k + 1 < n
                             q = at.call(k + 1)
                             [(ctrl[0] + q[0]) / 2.0, (ctrl[1] + q[1]) / 2.0]
                           else
                             mid
                           end
                return nil unless push_quad(edges, cur, ctrl, next_mid)

                cur = next_mid
              end
              next
            end

            start = at.call(first_on)
            cur = start
            ctrl = nil
            (1..n).each do |k|
              idx = first_on + k
              p = at.call(idx)
              if is_on.call(idx)
                if ctrl
                  return nil unless push_quad(edges, cur, ctrl, p)

                  ctrl = nil
                else
                  return nil unless push_edge(edges, cur, p)
                end
                cur = p
              elsif ctrl
                mid = [(ctrl[0] + p[0]) / 2.0, (ctrl[1] + p[1]) / 2.0]
                return nil unless push_quad(edges, cur, ctrl, mid)

                cur = mid
                ctrl = p
              else
                ctrl = p
              end
            end
            if ctrl
              return nil unless push_quad(edges, cur, ctrl, start)
            elsif push_edge(edges, cur, start).nil?
              return nil
            end
          end
        end
        edges
      end
    end
  end
end
