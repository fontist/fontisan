# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Converts a variable CFF2 font into a variable TrueType font
      # (glyf + gvar).
      #
      # Every CFF2 VarStore region becomes a gvar tuple region; each glyph's
      # CharString is evaluated with one region active at a time to recover
      # default coordinates and per-region deltas (linear blend semantics),
      # then converted to a quadratic outline with a shared subdivision plan
      # so every master has identical point topology. The resulting gvar
      # tuples carry the per-point deltas; hmtx/hhea/head/maxp are rebuilt to
      # match the TrueType outlines, and format-independent variation tables
      # (fvar, avar, STAT, HVAR, VVAR, MVAR) are copied unchanged.
      #
      # CFF2 CharStrings that use operators non-linear in the variation
      # scalars, or whose path topology changes with variation, raise
      # {Fontisan::UnsupportedVariationConversionError} instead of silently
      # emitting a default-only font.
      class Cff2ToTtf
        # Cubic-to-quadratic approximation tolerance in font units.
        DEFAULT_TOLERANCE = 0.5

        EXCLUDED_TABLES = %w[CFF2 CFF cvar hmtx hhea maxp head glyf loca
                             gvar].freeze
        VARIATION_TABLES = %w[fvar avar STAT HVAR VVAR MVAR gvar cvar].freeze

        # @param tables [Hash<String, String>] source font tables
        # @param tolerance [Float] cubic-to-quadratic error tolerance
        # @param preserve_variation [Boolean] preserve variation data
        #   (false builds a static default-outline TrueType font)
        def initialize(tables, tolerance: DEFAULT_TOLERANCE,
                       preserve_variation: true)
          @tables = tables
          @tolerance = tolerance
          @preserve_variation = preserve_variation
        end

        # @return [Hash<String, String>] variable TrueType font tables
        def convert
          cff2 = Tables::Cff2.read(@tables["CFF2"])
          num_glyphs = parse_num_glyphs
          unless cff2.glyph_count == num_glyphs
            raise Fontisan::CorruptedTableError,
                  "CFF2 CharStrings count (#{cff2.glyph_count}) does not " \
                  "match maxp.numGlyphs (#{num_glyphs})"
          end

          axis_count = parse_axis_count(cff2)
          regions = build_region_set(cff2, axis_count)
          region_count = regions.size

          glyphs = []
          tuples_by_glyph = Array.new(num_glyphs) { [] }
          num_glyphs.times do |glyph_id|
            outline = convert_glyph(cff2, glyph_id, region_count, regions,
                                    tuples_by_glyph[glyph_id])
            glyphs << TrueTypeGlyphWriter::Glyph.new(
              x: outline.x, y: outline.y, on_curve: outline.on_curve,
              end_pts: outline.end_pts
            )
          end

          glyf, loca, = TrueTypeGlyphWriter.build_tables(glyphs)

          excluded = EXCLUDED_TABLES.dup
          excluded.concat(VARIATION_TABLES) unless @preserve_variation
          result = {}
          @tables.each do |tag, data|
            next if excluded.include?(tag)

            result[tag] = data if data
          end

          result["glyf"] = glyf
          result["loca"] = loca
          if @preserve_variation &&
              (@tables["fvar"] || tuples_by_glyph.any?(&:any?))
            result["gvar"] = GvarTableWriter.build(
              axis_count: axis_count,
              glyph_count: num_glyphs,
              tuples_by_glyph: tuples_by_glyph,
            )
          end
          result["maxp"] = build_maxp(glyphs, num_glyphs)
          result["head"] = build_head(@tables["head"], glyphs)
          hmtx, hhea = build_hmtx_hhea(@tables, glyphs)
          result["hmtx"] = hmtx
          result["hhea"] = hhea
          result
        end

        private

        # numGlyphs from maxp (u16 at offset 4).
        def parse_num_glyphs
          maxp = @tables["maxp"]
          unless maxp && maxp.bytesize >= 6
            raise Fontisan::MissingTableError, "Font missing maxp table"
          end

          maxp.byteslice(4, 2).unpack1("n")
        end

        # Axis count from fvar, falling back to the CFF2 region list.
        def parse_axis_count(cff2)
          fvar = @tables["fvar"]
          if fvar && fvar.bytesize >= 10
            return fvar.byteslice(8, 2).unpack1("n")
          end

          regions = cff2.var_store&.regions
          regions&.first&.length || 0
        end

        # Build the shared region set from the CFF2 VarStore.
        def build_region_set(cff2, axis_count)
          return RegionSet.new(axis_count: 0) unless @preserve_variation

          var_store = cff2.var_store
          if var_store&.regions&.any?
            set = RegionSet.from_cff2(var_store.regions)
            if axis_count.positive? && set.axis_count != axis_count
              raise Fontisan::VariationConversionError,
                    "CFF2 variation region axis count (#{set.axis_count}) " \
                    "does not match fvar axis count (#{axis_count})"
            end
            return set
          end

          RegionSet.new(axis_count: axis_count)
        end

        # Convert one glyph's CharStrings to a quadratic outline and append
        # its gvar tuples.
        def convert_glyph(cff2, glyph_id, region_count, regions, tuples)
          var_store = cff2.var_store
          probe = RegionBasisBlendState.new(var_store)
          charstring = cff2.charstring_for_glyph(glyph_id,
                                                 blend_state: probe)
          if charstring.nil?
            return Cff2QuadraticBuilder::Outline.new(
              x: [], y: [], on_curve: [], end_pts: [],
              x_deltas: Array.new(region_count) { [] },
              y_deltas: Array.new(region_count) { [] }
            )
          end

          ensure_linear!(charstring, glyph_id)
          default_commands = charstring.path
          region_commands = Array.new(region_count)
          if @preserve_variation
            probe.used_region_indexes.each do |region|
              state = RegionBasisBlendState.new(var_store,
                                                active_region: region)
              basis = cff2.charstring_for_glyph(glyph_id, blend_state: state)
              ensure_linear!(basis, glyph_id)
              region_commands[region] = delta_commands(
                default_commands, basis.path, glyph_id, region
              )
            end
          end

          outline = Cff2QuadraticBuilder.build(
            default_commands, region_commands, region_count,
            tolerance: @tolerance
          )
          append_tuples(outline, regions, region_count, tuples) if
            @preserve_variation
          outline
        end

        # Reject CharStrings that cannot be decomposed into linear per-region
        # deltas.
        def ensure_linear!(charstring, glyph_id)
          operations = charstring.nonlinear_operations
          return if operations.empty?

          raise Fontisan::UnsupportedVariationConversionError,
                "CFF2 glyph #{glyph_id} uses non-linear CharString " \
                "operator(s) #{operations.uniq.join(', ')}; cannot convert " \
                "to linear gvar tuple deltas"
        end

        # Compute per-coordinate deltas between the default path and a
        # single-region basis evaluation.
        def delta_commands(default_commands, basis_commands, glyph_id, region)
          if default_commands.length != basis_commands.length
            raise Fontisan::UnsupportedVariationConversionError,
                  "CFF2 glyph #{glyph_id} region #{region} changes path " \
                  "topology (#{default_commands.length} vs " \
                  "#{basis_commands.length} commands); cannot convert to gvar"
          end

          default_commands.each_with_index.map do |command, index|
            basis = basis_commands[index]
            unless command[:type] == basis[:type]
              raise Fontisan::UnsupportedVariationConversionError,
                    "CFF2 glyph #{glyph_id} region #{region} changes " \
                    "command type (#{command[:type]} vs #{basis[:type]}); " \
                    "cannot convert to gvar"
            end

            delta = { type: command[:type] }
            CubicVariablePath::COORD_KEYS.fetch(command[:type]).each do |key|
              delta[key] = basis[key].to_f - command[key].to_f
            end
            delta
          end
        end

        # Append one gvar tuple per region with any non-zero point delta.
        # Phantom point deltas stay zero: advance variation is carried by
        # HVAR, as in the CFF2 source.
        def append_tuples(outline, regions, region_count, tuples)
          outline.point_count
          region_count.times do |region|
            dx = outline.x_deltas[region]
            dy = outline.y_deltas[region]
            next unless dx.any?(&:nonzero?) || dy.any?(&:nonzero?)

            tuples << GvarTableWriter::Tuple.new(
              region: regions.regions[region],
              dx: dx + [0, 0, 0, 0],
              dy: dy + [0, 0, 0, 0],
            )
          end
        end

        # maxp version 1.0 for TrueType outlines.
        def build_maxp(glyphs, num_glyphs)
          max_points = glyphs.map { |glyph| glyph.x.length }.max || 0
          max_contours = glyphs.map { |glyph| glyph.end_pts.length }.max || 0
          [0x00010000, num_glyphs, max_points, max_contours, 0, 0, 2,
           0, 0, 0, 0, 0, 0, 0, 0].pack("Nnnnnnnnnnnnnnn")
        end

        # Copy head, set long loca format, and update the font bounding box
        # to the generated outlines' union.
        def build_head(head, glyphs)
          unless head && head.bytesize >= 52
            raise Fontisan::MissingTableError, "Font missing head table"
          end

          data = head.dup
          data[50, 2] = [1].pack("n")
          non_empty = glyphs.reject { |glyph| glyph.x.empty? }
          unless non_empty.empty?
            data[36, 8] = [
              non_empty.map { |glyph| glyph.x.min }.min,
              non_empty.map { |glyph| glyph.y.min }.min,
              non_empty.map { |glyph| glyph.x.max }.max,
              non_empty.map { |glyph| glyph.y.max }.max,
            ].pack("s>4")
          end
          data
        end

        # Rebuild hmtx/hhea for the generated glyphs: advances come from the
        # source hmtx; left side bearings are the generated glyph xMin.
        def build_hmtx_hhea(tables, glyphs)
          hhea = tables["hhea"]
          hmtx = tables["hmtx"]
          unless hhea && hhea.bytesize >= 36 && hmtx
            raise Fontisan::MissingTableError,
                  "Font missing hhea or hmtx table"
          end

          num_glyphs = glyphs.length
          hmetrics_count = hhea.byteslice(34, 2).unpack1("n")
          advances, source_lsbs = parse_hmtx(hmtx, hmetrics_count, num_glyphs)

          new_hmtx = +"".b
          lsbs = []
          glyphs.each_with_index do |glyph, glyph_id|
            advance = advances[glyph_id]
            lsb = if glyph.x.empty?
                    source_lsbs[glyph_id]
                  else
                    glyph.x.min
                  end
            lsbs << lsb
            new_hmtx << [advance, lsb].pack("ns>")
          end

          new_hhea = hhea.dup
          new_hhea[34, 2] = [num_glyphs].pack("n")
          update_hhea_stats(new_hhea, glyphs, advances, lsbs)
          [new_hmtx, new_hhea]
        end

        # Parse source hmtx into per-glyph advances and lsbs.
        def parse_hmtx(hmtx, hmetrics_count, num_glyphs)
          advances = []
          lsbs = []
          pos = 0
          [hmetrics_count, num_glyphs].min.times do |index|
            advance, lsb = hmtx.byteslice(index * 4, 4).unpack("ns>")
            advances << (advance || 0)
            lsbs << (lsb || 0)
            pos = (index + 1) * 4
          end
          (hmetrics_count...num_glyphs).each do |index|
            lsb = hmtx.byteslice(pos + ((index - hmetrics_count) * 2),
                                 2)&.unpack1("s>")
            advances << (advances.last || 0)
            lsbs << (lsb || 0)
          end
          [advances, lsbs]
        end

        # Update hhea advanceWidthMax / minLSB / minRSB / xMaxExtent.
        def update_hhea_stats(hhea, glyphs, advances, lsbs)
          drawn = glyphs.each_index.reject { |index| glyphs[index].x.empty? }
          max_advance = advances.max || 0
          if drawn.empty?
            hhea[10, 2] = [max_advance].pack("n")
          else
            min_lsb = drawn.map { |index| lsbs[index] }.min
            min_rsb = drawn.map do |index|
              glyph = glyphs[index]
              advances[index] - lsbs[index] - (glyph.x.max - glyph.x.min)
            end.min
            max_extent = drawn.map do |index|
              glyphs[index].x.min + (glyphs[index].x.max - glyphs[index].x.min)
            end.max
            hhea[10, 8] = [max_advance, min_lsb, min_rsb,
                           max_extent].pack("ns>s>s>")
          end
        end
      end
    end
  end
end
