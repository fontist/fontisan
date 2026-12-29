# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Reads a TrueType variable font (glyf, loca, gvar, fvar) into flattened
      # per-glyph geometry with per-region point deltas.
      #
      # TrueType composites are flattened: a composite's outline is the union
      # of its transformed component outlines (recursively), and its
      # variation is the component outlines' variation transformed the same
      # way plus the composite's own gvar deltas for each component offset.
      # Phantom point deltas are tracked separately so advance-width
      # variation can be carried into HVAR for CFF2 output.
      #
      # Regions come from the gvar tuple variation headers: a tuple with an
      # intermediate start/end tuple defines that region, and a peak-only
      # tuple defines the default triangle from the default instance to the
      # peak.
      class TrueTypeGeometry
        # gvar composite point matching flag (args are point numbers, not
        # x/y offsets) — not supported by the flattener.
        ARGS_ARE_XY_VALUES = 0x0002
        HAVE_SCALE = 0x0008
        HAVE_XY_SCALE = 0x0040
        HAVE_TWO_BY_TWO = 0x0080

        # Flattened glyph: default points (floats), per-region point deltas,
        # and per-region phantom point deltas (4 phantom points per region).
        class FlattenedGlyph
          # @return [Array<Float>] default x coordinates
          attr_reader :x

          # @return [Array<Float>] default y coordinates
          attr_reader :y

          # @return [Array<Boolean>] on-curve flags
          attr_reader :on_curve

          # @return [Array<Integer>] last point index per contour
          attr_reader :end_pts

          # @return [Array<Array<Float>>] per-region x delta per point
          attr_reader :x_deltas

          # @return [Array<Array<Float>>] per-region y delta per point
          attr_reader :y_deltas

          # @return [Array<Array<Float>>] per-region x deltas of the four
          #   phantom points
          attr_reader :phantom_dx

          # @return [Array<Array<Float>>] per-region y deltas of the four
          #   phantom points
          attr_reader :phantom_dy

          # @return [Integer] number of regions
          attr_reader :region_count

          def initialize(x:, y:, on_curve:, end_pts:, x_deltas:, y_deltas:,
                         phantom_dx:, phantom_dy:)
            @x = x
            @y = y
            @on_curve = on_curve
            @end_pts = end_pts
            @x_deltas = x_deltas
            @y_deltas = y_deltas
            @phantom_dx = phantom_dx
            @phantom_dy = phantom_dy
            @region_count = x_deltas.length
          end

          def point_count
            @x.length
          end

          def empty?
            @x.empty?
          end

          # @param region [Integer]
          # @return [Array<Float>] x deltas for the region (zero-filled)
          def delta_x(region)
            @x_deltas[region] || Array.new(@x.length, 0.0)
          end

          # @param region [Integer]
          # @return [Array<Float>] y deltas for the region (zero-filled)
          def delta_y(region)
            @y_deltas[region] || Array.new(@y.length, 0.0)
          end

          # Advance-width delta of the region (pp2.x - pp1.x).
          #
          # @param region [Integer]
          # @return [Float]
          def advance_delta(region)
            phantom = @phantom_dx[region] || [0.0, 0.0, 0.0, 0.0]
            phantom[1].to_f - phantom[0].to_f
          end
        end

        # Parsed gvar tuple with its region index in the shared RegionSet.
        ParsedTuple = Struct.new(:region_index, :points, :dx, :dy,
                                 keyword_init: true)

        # @return [Integer] number of variation axes
        attr_reader :axis_count

        # @return [Integer] maxp.numGlyphs
        attr_reader :num_glyphs

        # @return [RegionSet] shared regions across all glyphs
        attr_reader :region_set

        # @param tables [Hash<String, String>] raw font tables
        def initialize(tables)
          @tables = tables
          @axis_count = determine_axis_count
          @num_glyphs = determine_num_glyphs
          @head = tables["head"]
          @glyf = tables["glyf"] || "".b
          @loca_offsets = parse_loca
          @region_set = RegionSet.new(axis_count: @axis_count)
          @tuples = {}
          @gvar_reader = build_gvar_reader
          collect_tuples
        end

        # Flatten one glyph to default geometry + per-region deltas.
        #
        # @param glyph_id [Integer]
        # @return [FlattenedGlyph]
        def flatten_glyph(glyph_id)
          flatten(glyph_id, [], {})
        end

        # Advance-width delta per region for a glyph, derived from its gvar
        # phantom points (pp2.x - pp1.x), matching HVAR semantics.
        #
        # @param glyph_id [Integer]
        # @return [Array<Float>]
        def advance_deltas(glyph_id)
          deltas = Array.new(@region_set.size, 0.0)
          tuples = @tuples[glyph_id]
          return deltas if tuples.nil? || tuples.empty?

          point_count = geometry_point_count(glyph_id)
          tuples.each do |tuple|
            phantom_dx = phantom_deltas_for(tuple, point_count).first
            deltas[tuple.region_index] += phantom_dx[1].to_f - phantom_dx[0].to_f
          end
          deltas
        end

        # Advance-width deltas for every glyph.
        #
        # @return [Array<Array<Float>>]
        def advance_deltas_all
          Array.new(@num_glyphs) { |glyph_id| advance_deltas(glyph_id) }
        end

        # Whether any glyph varies horizontally in advance width.
        #
        # @return [Boolean]
        def advance_variation?
          @num_glyphs.times.any? do |glyph_id|
            advance_deltas(glyph_id).any? { |value| !value.zero? }
          end
        end

        private

        # Determine axis count from fvar (or gvar when fvar is absent).
        def determine_axis_count
          fvar = @tables["fvar"]
          if fvar && fvar.bytesize >= 10
            # fvar header: major, minor, axesArrayOffset (Offset16),
            # reserved, axisCount, axisSize, instanceCount, instanceSize.
            return fvar.byteslice(8, 2).unpack1("n")
          end

          gvar = @tables["gvar"]
          if gvar && gvar.bytesize >= 20
            return gvar.byteslice(4, 2).unpack1("n")
          end

          0
        end

        # numGlyphs from maxp v0.5 / v1.0 (u16 at offset 4).
        def determine_num_glyphs
          maxp = @tables["maxp"]
          unless maxp && maxp.bytesize >= 6
            raise Fontisan::MissingTableError, "TrueType font missing maxp table"
          end

          maxp.byteslice(4, 2).unpack1("n")
        end

        # Parse loca into glyph data ranges.
        def parse_loca
          loca = @tables["loca"]
          unless loca
            raise Fontisan::MissingTableError,
                  "TrueType font missing loca table"
          end

          format = if @head && @head.bytesize >= 52
                     @head.byteslice(50, 2).unpack1("s>")
                   else
                     1
                   end
          raw = case format
                when 0
                  loca.unpack("n*").map { |value| value * 2 }
                when 1
                  loca.unpack("N*")
                else
                  raise Fontisan::CorruptedTableError,
                        "Invalid head.indexToLocFormat: #{format}"
                end

          if raw.length < @num_glyphs + 1
            raise Fontisan::CorruptedTableError,
                  "loca table has #{raw.length} offsets for " \
                  "#{@num_glyphs} glyphs"
          end
          raw.last(@num_glyphs + 1)
        end

        # Build the gvar tuple reader when gvar is present.
        def build_gvar_reader
          gvar = @tables["gvar"]
          return nil if gvar.nil? || gvar.empty?

          Variation::Instancing::GvarReader.new(gvar)
        end

        # Parse every glyph's gvar tuples once, collecting the shared region
        # set and keeping tuple data for glyphs that vary.
        def collect_tuples
          return unless @gvar_reader

          @num_glyphs.times do |glyph_id|
            point_count = geometry_point_count(glyph_id)
            raw_tuples = @gvar_reader.tuples_for(glyph_id, point_count + 4)
            next if raw_tuples.nil? || raw_tuples.empty?

            parsed = raw_tuples.map do |tuple|
              region = Region.from_gvar(tuple.peak, tuple.start, tuple[:end])
              ParsedTuple.new(
                region_index: @region_set.add(region),
                points: tuple.points,
                dx: tuple.dx,
                dy: tuple.dy,
              )
            end
            @tuples[glyph_id] = parsed
          end
        end

        # Number of geometry points (outline points for a simple glyph, number
        # of components for a composite) without fully parsing the glyph.
        def geometry_point_count(glyph_id)
          data = glyph_bytes(glyph_id)
          return 0 if data.nil? || data.empty?

          num_contours = data.byteslice(0, 2).unpack1("s>")
          if num_contours.zero?
            0
          elsif num_contours.positive?
            end_pts = data.byteslice(10, num_contours * 2).unpack("n*")
            end_pts.empty? ? 0 : end_pts.last + 1
          else
            count_components(data)
          end
        end

        # Count components in compound glyph data.
        def count_components(data)
          pos = 10
          count = 0
          loop do
            flags, = data.byteslice(pos, 4).unpack("nn")
            break if flags.nil?

            pos += 4
            pos += flags.anybits?(0x0001) ? 4 : 2
            pos += if flags.anybits?(HAVE_TWO_BY_TWO) then 8
                   elsif flags.anybits?(HAVE_XY_SCALE) then 4
                   elsif flags.anybits?(HAVE_SCALE) then 2
                   else 0
                   end
            count += 1
            break unless flags.anybits?(0x0020)
          end
          count
        end

        # Raw glyph bytes for +glyph_id+.
        def glyph_bytes(glyph_id)
          return "".b if glyph_id.negative? || glyph_id >= @num_glyphs

          start_offset = @loca_offsets[glyph_id]
          end_offset = @loca_offsets[glyph_id + 1]
          if start_offset.nil? || end_offset.nil? || start_offset > end_offset ||
              end_offset > @glyf.bytesize
            raise Fontisan::CorruptedTableError,
                  "glyf offsets out of range for glyph #{glyph_id}"
          end
          return "".b if start_offset == end_offset

          @glyf.byteslice(start_offset, end_offset - start_offset)
        end

        # Parse the glyph record via GlyphOutline.
        #
        # @param glyph_id [Integer]
        # @return [Variation::Instancing::GlyphOutline]
        def outline_for(glyph_id)
          Variation::Instancing::GlyphOutline.parse(glyph_bytes(glyph_id))
        end

        # Flatten a glyph, recursively flattening composite components.
        #
        # @param glyph_id [Integer]
        # @param stack [Array<Integer>] ancestor glyph ids (cycle guard)
        # @param memo [Hash<Integer, FlattenedGlyph>] per-call memo
        # @return [FlattenedGlyph]
        def flatten(glyph_id, stack, memo)
          return memo[glyph_id] if memo.key?(glyph_id)
          if stack.include?(glyph_id)
            raise Fontisan::UnsupportedVariationConversionError,
                  "Composite glyph cycle involving glyph #{glyph_id}"
          end

          outline = outline_for(glyph_id)
          result = if outline.composite?
                     flatten_composite(glyph_id, outline, stack + [glyph_id],
                                       memo)
                   else
                     flatten_simple(glyph_id, outline)
                   end
          memo[glyph_id] = result
        end

        # Flatten a simple glyph: outline points plus gvar deltas expanded
        # with IUP.
        def flatten_simple(glyph_id, outline)
          count = outline.empty? ? 0 : outline.point_count
          points = outline.empty? ? [] : outline.points
          xs = Array.new(count) { |index| points[index][0].to_f }
          ys = Array.new(count) { |index| points[index][1].to_f }
          on_curve = outline.empty? ? [] : outline.on_curve.dup
          end_pts = outline.empty? ? [] : outline.end_pts.dup
          region_count = @region_set.size
          x_deltas = Array.new(region_count) { Array.new(count, 0.0) }
          y_deltas = Array.new(region_count) { Array.new(count, 0.0) }
          phantom_dx = Array.new(region_count) { [0.0, 0.0, 0.0, 0.0] }
          phantom_dy = Array.new(region_count) { [0.0, 0.0, 0.0, 0.0] }

          (@tuples[glyph_id] || []).each do |tuple|
            region = tuple.region_index
            expanded = expand_simple_tuple(tuple, count, xs, ys, end_pts)
            expanded[:dx].each_with_index do |value, index|
              x_deltas[region][index] += value
            end
            expanded[:dy].each_with_index do |value, index|
              y_deltas[region][index] += value
            end
            4.times do |index|
              phantom_dx[region][index] += expanded[:phantom_dx][index]
              phantom_dy[region][index] += expanded[:phantom_dy][index]
            end
          end

          FlattenedGlyph.new(
            x: xs, y: ys, on_curve: on_curve, end_pts: end_pts,
            x_deltas: x_deltas, y_deltas: y_deltas,
            phantom_dx: phantom_dx, phantom_dy: phantom_dy
          )
        end

        # Expand one tuple for a simple glyph: scatter explicit deltas,
        # apply IUP on the outline contours, split off the phantom points.
        def expand_simple_tuple(tuple, count, x_coords, y_coords, end_pts)
          if tuple.points.nil?
            dx = pad_to(tuple.dx, count + 4, 0.0)
            dy = pad_to(tuple.dy, count + 4, 0.0)
            {
              dx: dx.first(count),
              dy: dy.first(count),
              phantom_dx: dx[count, 4] || [0.0, 0.0, 0.0, 0.0],
              phantom_dy: dy[count, 4] || [0.0, 0.0, 0.0, 0.0],
            }
          else
            sparse_x = Array.new(count)
            sparse_y = Array.new(count)
            phantom_dx = [0.0, 0.0, 0.0, 0.0]
            phantom_dy = [0.0, 0.0, 0.0, 0.0]
            tuple.points.each_with_index do |point_index, position|
              next if point_index >= count + 4

              if point_index < count
                sparse_x[point_index] = tuple.dx[position].to_f
                sparse_y[point_index] = tuple.dy[position].to_f
              else
                slot = point_index - count
                phantom_dx[slot] = tuple.dx[position].to_f
                phantom_dy[slot] = tuple.dy[position].to_f
              end
            end
            {
              dx: expand_iup(sparse_x, x_coords, end_pts),
              dy: expand_iup(sparse_y, y_coords, end_pts),
              phantom_dx: phantom_dx,
              phantom_dy: phantom_dy,
            }
          end
        end

        # Expand inferred untouched points (IUP) for a simple glyph's contour
        # deltas. +deltas+ holds nil for untouched points.
        def expand_iup(deltas, coordinates, end_pts)
          result = deltas.dup
          start = 0
          end_pts.each do |last|
            touched = (start..last).reject { |index| result[index].nil? }
            if touched.empty?
              (start..last).each { |index| result[index] = 0.0 }
            elsif touched.length == 1
              value = result[touched.first]
              (start..last).each { |index| result[index] = value }
            else
              touched.each_with_index do |point_index, position|
                next_index = touched[(position + 1) % touched.length]
                index = point_index
                loop do
                  index = index == last ? start : index + 1
                  break if index == next_index

                  result[index] = iup_value(
                    coordinates[index],
                    coordinates[point_index], result[point_index],
                    coordinates[next_index], result[next_index]
                  )
                end
              end
            end
            start = last + 1
          end
          result.map { |value| value.nil? ? 0.0 : value }
        end

        # Single inferred delta between two touched points.
        def iup_value(coord, ref1, delta1, ref2, delta2)
          return (delta1 == delta2 ? delta1 : 0.0) if ref1 == ref2

          if ref1 > ref2
            ref1, delta1, ref2, delta2 = ref2, delta2, ref1, delta1
          end
          return delta1 if coord <= ref1
          return delta2 if coord >= ref2

          delta1 + ((coord - ref1) * (delta2 - delta1) / (ref2 - ref1).to_f)
        end

        # Flatten a composite glyph: transform and concatenate component
        # outlines, add the composite's own component-offset deltas, and
        # carry the composite's own phantom point deltas.
        def flatten_composite(glyph_id, outline, stack, memo)
          components = outline.components
          region_count = @region_set.size
          offset_dx = Array.new(region_count) { Array.new(components.length, 0.0) }
          offset_dy = Array.new(region_count) { Array.new(components.length, 0.0) }
          phantom_dx = Array.new(region_count) { [0.0, 0.0, 0.0, 0.0] }
          phantom_dy = Array.new(region_count) { [0.0, 0.0, 0.0, 0.0] }

          (@tuples[glyph_id] || []).each do |tuple|
            region = tuple.region_index
            expanded = expand_composite_tuple(tuple, components.length)
            expanded[:offset_dx].each_with_index do |value, index|
              offset_dx[region][index] += value
            end
            expanded[:offset_dy].each_with_index do |value, index|
              offset_dy[region][index] += value
            end
            4.times do |index|
              phantom_dx[region][index] += expanded[:phantom_dx][index]
              phantom_dy[region][index] += expanded[:phantom_dy][index]
            end
          end

          xs = []
          ys = []
          on_curve = []
          end_pts = []
          x_deltas = Array.new(region_count) { [] }
          y_deltas = Array.new(region_count) { [] }

          components.each_with_index do |component, component_index|
            flatten_component(
              glyph_id, component, component_index,
              offset_dx, offset_dy,
              xs, ys, on_curve, end_pts, x_deltas, y_deltas,
              stack, memo
            )
          end

          FlattenedGlyph.new(
            x: xs, y: ys, on_curve: on_curve, end_pts: end_pts,
            x_deltas: x_deltas, y_deltas: y_deltas,
            phantom_dx: phantom_dx, phantom_dy: phantom_dy
          )
        end

        # Expand one composite tuple: component offset deltas (first k
        # points) and phantom point deltas (points k..k+3). Composites use no
        # IUP.
        def expand_composite_tuple(tuple, component_count)
          offset_dx = Array.new(component_count, 0.0)
          offset_dy = Array.new(component_count, 0.0)
          phantom_dx = [0.0, 0.0, 0.0, 0.0]
          phantom_dy = [0.0, 0.0, 0.0, 0.0]
          total = component_count + 4

          if tuple.points.nil?
            dx = pad_to(tuple.dx, total, 0.0)
            dy = pad_to(tuple.dy, total, 0.0)
            component_count.times do |index|
              offset_dx[index] = dx[index].to_f
              offset_dy[index] = dy[index].to_f
            end
            4.times do |index|
              phantom_dx[index] = dx[component_count + index].to_f
              phantom_dy[index] = dy[component_count + index].to_f
            end
          else
            tuple.points.each_with_index do |point_index, position|
              next if point_index >= total

              if point_index < component_count
                offset_dx[point_index] = tuple.dx[position].to_f
                offset_dy[point_index] = tuple.dy[position].to_f
              else
                slot = point_index - component_count
                phantom_dx[slot] = tuple.dx[position].to_f
                phantom_dy[slot] = tuple.dy[position].to_f
              end
            end
          end

          {
            offset_dx: offset_dx,
            offset_dy: offset_dy,
            phantom_dx: phantom_dx,
            phantom_dy: phantom_dy,
          }
        end

        # Transform one component's flattened glyph and append it to the
        # composite accumulator.
        def flatten_component(glyph_id, component, component_index,
                              offset_dx, offset_dy,
                              x_coords, y_coords, on_curve, end_pts,
                              x_deltas, y_deltas,
                              stack, memo)
          unless component.flags.anybits?(ARGS_ARE_XY_VALUES)
            raise Fontisan::UnsupportedVariationConversionError,
                  "Composite glyph #{glyph_id} component #{component_index} " \
                  "uses point matching (ARGS_ARE_XY_VALUES unset); only " \
                  "x/y-offset components can be converted"
          end

          a, b, c, d = component_matrix(component)
          offset_x = component.arg1.to_f
          offset_y = component.arg2.to_f
          sub = flatten(component.gid, stack, memo)
          base = x_coords.length

          sub.x.each_with_index do |x, index|
            y = sub.y[index]
            x_coords << (a * x) + (c * y) + offset_x
            y_coords << (b * x) + (d * y) + offset_y
            on_curve << sub.on_curve[index]
            x_deltas.each_with_index do |region_deltas, region|
              dx = sub.x_deltas[region][index]
              dy = sub.y_deltas[region][index]
              region_deltas << (a * dx) + (c * dy) +
                offset_dx[region][component_index]
            end
            y_deltas.each_with_index do |region_deltas, region|
              dx = sub.x_deltas[region][index]
              dy = sub.y_deltas[region][index]
              region_deltas << (b * dx) + (d * dy) +
                offset_dy[region][component_index]
            end
          end

          sub.end_pts.each { |last| end_pts << (base + last) }
        end

        # 2x2 component transform matrix (a, b, c, d).
        def component_matrix(component)
          transform = component.transform || "".b
          case transform.bytesize
          when 2
            scale = transform.unpack1("s>") / 16_384.0
            [scale, 0.0, 0.0, scale]
          when 4
            scale_x, scale_y = transform.unpack("s>s>").map { |v| v / 16_384.0 }
            [scale_x, 0.0, 0.0, scale_y]
          when 8
            x_scale, scale_01, scale_10, y_scale =
              transform.unpack("s>4").map { |v| v / 16_384.0 }
            [x_scale, scale_01, scale_10, y_scale]
          else
            [1.0, 0.0, 0.0, 1.0]
          end
        end

        # Phantom deltas for a tuple: [4 dx, 4 dy].
        def phantom_deltas_for(tuple, point_count)
          total = point_count + 4
          if tuple.points.nil?
            dx = pad_to(tuple.dx, total, 0.0)[point_count, 4]
            dy = pad_to(tuple.dy, total, 0.0)[point_count, 4]
          else
            dx = [0.0, 0.0, 0.0, 0.0]
            dy = [0.0, 0.0, 0.0, 0.0]
            tuple.points.each_with_index do |point_index, position|
              next if point_index < point_count || point_index >= total

              slot = point_index - point_count
              dx[slot] = tuple.dx[position].to_f
              dy[slot] = tuple.dy[position].to_f
            end
          end
          [dx, dy]
        end

        # Return an array of at least +length+ floats, zero-padded.
        def pad_to(values, length, default)
          result = Array.new(length, default)
          Array(values).each_with_index do |value, index|
            break if index >= length

            result[index] = value.to_f
          end
          result
        end
      end
    end
  end
end
