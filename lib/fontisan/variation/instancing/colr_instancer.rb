# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Resolves the COLR v1 variation data of a variable font for a static
      # instance: every PaintVar* paint, VarColorLine stop, VarAffine2x3
      # transform and ClipBoxFormat2 clip box gets its scaled delta applied at
      # the normalized location, and the COLR table is rewritten as a static
      # version 1 table (no DeltaSetIndexMap, no ItemVariationStore).
      #
      # Mirrors the Rust engine's `instance::colr::instance_colr`: the same
      # base/sequence delta lookup (`varIndexBase + field` -> DeltaSetIndexMap
      # -> ItemVariationStore, identity mapping when the map is absent, the
      # last map entry for indices past `mapCount`, 0xFFFFFFFF / 0xFFFF/0xFFFF
      # meaning no variation), the same `ot_round` rounding, clamping (alpha to
      # [0, 1], F2DOT14/FWORD to i16, UFWORD to u16, Fixed to i32; variable
      # ClipBox bounds expand outward via floor/ceil) and the same canonical
      # output layout, so the Ruby tier and the engine tiers produce
      # byte-identical instanced COLR tables.
      #
      # Output layout: 34-byte v1 header, the v0 base glyph / layer records
      # (when any), BaseGlyphList, LayerList and ClipList; paints are emitted
      # depth-first with each child / color line / transform placed right after
      # its parent header (Offset24 relative to the parent's start); paint
      # offsets in BaseGlyphList and LayerList are Offset32 relative to their
      # table start.
      class ColrInstancer
        include BinaryHelpers

        HEADER_LEN = 34
        MAX_OFFSET24 = 0xFF_FFFF
        NO_VARIATION_INDEX = 0xFFFF_FFFF
        FOREGROUND_COLOR = 0xFFFF
        NODE_BUDGET = 65_536

        # @param tables [Hash{String=>String}] static instance table hash
        # @param norm [Array<Float>] normalized coordinates (fvar order)
        def initialize(tables, norm)
          @tables = tables
          @norm = norm
        end

        # Rewrite COLR in place when it is version 1. Version 0 tables (and
        # fonts without a COLR table) are left untouched.
        #
        # @return [Hash{String=>String}] the same table hash
        def resolve!
          data = @tables["COLR"]
          return @tables unless data
          return @tables if data.bytesize < 2

          colr = Tables::Colr.read(data)
          return @tables unless colr.version == 1

          @colr = colr
          raw = colr.raw_data
          @store = build_store(raw, colr)
          @map = build_map(raw, colr)
          @layer_paints = []
          @tables["COLR"] = rewrite
          @tables
        end

        private

        # ---------- variation data ----------

        def build_store(raw, colr)
          offset = colr.item_variation_store_offset.to_i
          return nil if offset.zero?

          if offset >= raw.bytesize
            raise CorruptedTableError,
                  "COLR itemVariationStoreOffset #{offset} is out of bounds"
          end

          ItemVariationStore.read(raw, offset)
        end

        def build_map(raw, colr)
          offset = colr.var_index_map_offset.to_i
          return nil if offset.zero?

          if offset >= raw.bytesize
            raise CorruptedTableError,
                  "DeltaSetIndexMap offset #{offset} is out of bounds"
          end

          format = raw.getbyte(offset)
          entry_format = raw.getbyte(offset + 1)
          count, pos =
            case format
            when 0
              [colr_u16(raw, offset + 2), offset + 4]
            when 1
              [colr_u32(raw, offset + 2), offset + 6]
            else
              raise CorruptedTableError,
                    "Failed to parse COLR table: Unsupported DeltaSetIndexMap " \
                    "format: #{format} (only formats 0 and 1 supported)"
            end
          inner_bits = (entry_format & 0x0F) + 1
          entry_size = ((entry_format & 0x30) >> 4) + 1
          bytes = count * entry_size
          if pos + bytes > raw.bytesize
            raise CorruptedTableError,
                  "Failed to parse COLR table: DeltaSetIndexMap is truncated"
          end

          {
            format: format,
            entry_format: entry_format,
            map_count: count,
            inner_bits: inner_bits,
            entry_size: entry_size,
            data: raw.byteslice(pos, bytes),
          }
        end

        def colr_u16(raw, pos)
          if pos + 2 > raw.bytesize
            raise CorruptedTableError,
                  "Failed to parse COLR table: DeltaSetIndexMap is truncated"
          end

          raw.byteslice(pos, 2).unpack1("n")
        end

        def colr_u32(raw, pos)
          if pos + 4 > raw.bytesize
            raise CorruptedTableError,
                  "Failed to parse COLR table: DeltaSetIndexMap is truncated"
          end

          raw.byteslice(pos, 4).unpack1("N")
        end

        def map_index(index)
          return nil unless @map
          return nil if @map[:map_count].zero?

          i = [index, @map[:map_count] - 1].min
          size = @map[:entry_size]
          entry = @map[:data].byteslice(i * size, size).bytes
            .inject(0) { |acc, b| (acc << 8) | b }
          inner = entry & ((1 << @map[:inner_bits]) - 1)
          [entry >> @map[:inner_bits], inner]
        end

        # Unrounded scaled delta for variable field +k+ of a varIndexBase
        # record: varIndexBase + k -> DeltaSetIndexMap (identity when absent)
        # -> item variation store delta at @norm.
        def delta_float(var_index_base, k)
          return 0.0 if var_index_base == NO_VARIATION_INDEX
          return 0.0 unless @store

          index = var_index_base + k
          return 0.0 if index > 0xFFFF_FFFF

          outer, inner =
            if @map
              pair = map_index(index)
              return 0.0 unless pair

              pair
            else
              [index >> 16, index & 0xFFFF]
            end
          return 0.0 if outer == 0xFFFF && inner == 0xFFFF

          @store.delta(outer, inner, @norm)
        end

        # The ot_round'ed delta for variable field +k+.
        def delta(var_index_base, k)
          ot_round(delta_float(var_index_base, k))
        end

        # ---------- static table ----------

        def rewrite
          colr = @colr
          paint_data = colr.base_glyph_paint_records.map do |record|
            @node_budget = NODE_BUDGET
            serialize_paint(colr.paint_for_glyph(record.glyph_id))
          end

          out = +"".b
          out << ("\x00".b * HEADER_LEN)

          # v0 tables (kept as-is; they carry no variation data).
          num_base = colr.base_glyph_records.length
          base_off = 0
          if num_base.positive?
            base_off = out.bytesize
            colr.base_glyph_records.each do |record|
              out << pack_u16(record.glyph_id) <<
                pack_u16(record.first_layer_index) <<
                pack_u16(record.num_layers)
            end
          end
          num_layer = colr.layer_records.length
          layer_off = 0
          if num_layer.positive?
            layer_off = out.bytesize
            colr.layer_records.each do |layer|
              out << pack_u16(layer.glyph_id) << pack_u16(layer.palette_index)
            end
          end

          # BaseGlyphList: count u32, (glyphID u16, paintOffset u32), paints.
          bgl_off = 0
          unless colr.base_glyph_paint_records.empty?
            bgl_off = out.bytesize
            bgl = +"".b
            bgl << pack_u32(paint_data.length)
            next_at = 4 + 6 * paint_data.length
            colr.base_glyph_paint_records.zip(paint_data).each do |record, paint|
              bgl << pack_u16(record.glyph_id) << pack_u32(next_at)
              next_at += paint.bytesize
            end
            paint_data.each { |paint| bgl << paint }
            out << bgl
          end

          # LayerList: count u32, paintOffsets u32, paints.
          layer_list_off = 0
          unless @layer_paints.empty?
            layer_list_off = out.bytesize
            ll = +"".b
            ll << pack_u32(@layer_paints.length)
            next_at = 4 + 4 * @layer_paints.length
            @layer_paints.each do |paint|
              if paint.nil? || paint.empty?
                raise CorruptedTableError,
                      "COLR LayerList entry was not serialized"
              end

              ll << pack_u32(next_at)
              next_at += paint.bytesize
            end
            ll << @layer_paints.join
            out << ll
          end

          # ClipList format 1: format, count, ClipRecords, ClipBoxes.
          clip_off = 0
          if (clip_list = colr.clip_list)
            clip_off = out.bytesize
            clips = clip_list.clips
            boxes = clips.map do |record|
              record.clip_box ? serialize_clip_box(record.clip_box) : nil
            end
            next_at = 5 + 7 * clips.length
            cl = +"".b
            cl << [1].pack("C") << pack_u32(clips.length)
            clips.each_with_index do |record, index|
              cl << pack_u16(record.start_glyph_id) <<
                pack_u16(record.end_glyph_id)
              if boxes[index]
                cl << pack_u24(next_at)
                next_at += boxes[index].bytesize
              else
                cl << pack_u24(0)
              end
            end
            boxes.compact.each { |box| cl << box }
            out << cl
          end

          header = pack_u16(1) + pack_u16(num_base) + pack_u32(base_off) +
            pack_u32(layer_off) + pack_u16(num_layer) + pack_u32(bgl_off) +
            pack_u32(layer_list_off) + pack_u32(clip_off) +
            pack_u32(0) + pack_u32(0)
          out[0, HEADER_LEN] = header
          out
        end

        # Resolve +paint+ to its static form and serialize it. A
        # PaintColrLayers node reserves its LayerList entries up front and
        # serializes each layer paint depth-first. Each paint node and color
        # stop charges the per-record node budget (a shared paint object
        # would otherwise expand the same sub-graph exponentially).
        def serialize_paint(paint)
          charge_paint(1)
          case paint
          when Tables::Colr::PaintColrLayers
            serialize_colr_layers(paint)
          when Tables::Colr::PaintSolid
            serialize_solid(paint)
          when Tables::Colr::PaintLinearGradient
            charge_paint(paint.color_line.stops.length)
            serialize_linear_gradient(paint)
          when Tables::Colr::PaintRadialGradient
            charge_paint(paint.color_line.stops.length)
            serialize_radial_gradient(paint)
          when Tables::Colr::PaintSweepGradient
            charge_paint(paint.color_line.stops.length)
            serialize_sweep_gradient(paint)
          when Tables::Colr::PaintGlyph
            serialize_glyph(paint)
          when Tables::Colr::PaintColrGlyph
            [11].pack("C") + pack_u16(paint.glyph_id)
          when Tables::Colr::PaintTransform
            serialize_transform(paint)
          when Tables::Colr::PaintTranslate
            serialize_translate(paint)
          when Tables::Colr::PaintScale
            serialize_scale(paint)
          when Tables::Colr::PaintScaleAroundCenter
            serialize_scale_around_center(paint)
          when Tables::Colr::PaintScaleUniform
            serialize_scale_uniform(paint)
          when Tables::Colr::PaintScaleUniformAroundCenter
            serialize_scale_uniform_around_center(paint)
          when Tables::Colr::PaintRotate
            serialize_rotate(paint)
          when Tables::Colr::PaintRotateAroundCenter
            serialize_rotate_around_center(paint)
          when Tables::Colr::PaintSkew
            serialize_skew(paint)
          when Tables::Colr::PaintSkewAroundCenter
            serialize_skew_around_center(paint)
          when Tables::Colr::PaintComposite
            serialize_composite(paint)
          else
            raise CorruptedTableError,
                  "Unsupported paint format: #{paint.format}"
          end
        end

        def serialize_colr_layers(paint)
          first = @layer_paints.length
          count = paint.layers.length
          if count > 255
            raise CorruptedTableError,
                  "COLR PaintColrLayers has more than 255 layers"
          end

          @layer_paints.concat(Array.new(count))
          paint.layers.each_with_index do |layer, index|
            @layer_paints[first + index] = serialize_paint(layer)
          end
          [1, count].pack("C2") + pack_u32(first)
        end

        def serialize_solid(paint)
          alpha = paint.alpha_raw
          alpha = add_alpha(alpha, delta(paint.var_index_base, 0)) if paint.variable?
          [2].pack("C") + pack_u16(paint.palette_index) + pack_i16(alpha)
        end

        def serialize_linear_gradient(paint)
          out = +"".b
          out << [4].pack("C") << pack_u24(16)
          values = [paint.x0, paint.y0, paint.x1, paint.y1, paint.x2, paint.y2]
          if paint.variable?
            base = paint.var_index_base
            values.each_with_index do |value, k|
              out << pack_i16(add_i16(value, delta(base, k)))
            end
            out << serialize_var_color_line(paint.color_line)
          else
            values.each { |value| out << pack_i16(value) }
            out << serialize_color_line(paint.color_line)
          end
          out
        end

        def serialize_radial_gradient(paint)
          out = +"".b
          out << [6].pack("C") << pack_u24(16)
          if paint.variable?
            base = paint.var_index_base
            out << pack_i16(add_i16(paint.x0, delta(base, 0)))
            out << pack_i16(add_i16(paint.y0, delta(base, 1)))
            out << pack_u16(add_u16(paint.radius0, delta(base, 2)))
            out << pack_i16(add_i16(paint.x1, delta(base, 3)))
            out << pack_i16(add_i16(paint.y1, delta(base, 4)))
            out << pack_u16(add_u16(paint.radius1, delta(base, 5)))
            out << serialize_var_color_line(paint.color_line)
          else
            out << pack_i16(paint.x0) << pack_i16(paint.y0) <<
              pack_u16(paint.radius0) << pack_i16(paint.x1) <<
              pack_i16(paint.y1) << pack_u16(paint.radius1)
            out << serialize_color_line(paint.color_line)
          end
          out
        end

        def serialize_sweep_gradient(paint)
          out = +"".b
          out << [8].pack("C") << pack_u24(12)
          values = [paint.center_x, paint.center_y,
                    paint.start_angle_raw, paint.end_angle_raw]
          if paint.variable?
            base = paint.var_index_base
            values.each_with_index do |value, k|
              out << pack_i16(add_i16(value, delta(base, k)))
            end
            out << serialize_var_color_line(paint.color_line)
          else
            values.each { |value| out << pack_i16(value) }
            out << serialize_color_line(paint.color_line)
          end
          out
        end

        def serialize_glyph(paint)
          child = serialize_paint(paint.paint)
          [10].pack("C") + pack_u24(6) + pack_u16(paint.glyph_id) + child
        end

        def serialize_transform(paint)
          child = serialize_paint(paint.paint)
          transform = paint.transform
          out = +"".b
          out << [12].pack("C") << pack_u24(7) << pack_u24(7 + child.bytesize)
          out << child
          values = [transform.xx_raw, transform.yx_raw, transform.xy_raw,
                    transform.yy_raw, transform.dx_raw, transform.dy_raw]
          if paint.format == 13
            base = transform.var_index_base
            values.each_with_index do |value, k|
              out << pack_i32(add_i32(value, delta(base, k)))
            end
          else
            values.each { |value| out << pack_i32(value) }
          end
          out
        end

        def serialize_translate(paint)
          child = serialize_paint(paint.paint)
          dx = paint.dx
          dy = paint.dy
          if paint.variable?
            dx = add_i16(dx, delta(paint.var_index_base, 0))
            dy = add_i16(dy, delta(paint.var_index_base, 1))
          end
          [14].pack("C") + pack_u24(8) + pack_i16(dx) + pack_i16(dy) + child
        end

        def serialize_scale(paint)
          child = serialize_paint(paint.paint)
          sx = paint.scale_x_raw
          sy = paint.scale_y_raw
          if paint.variable?
            sx = add_i16(sx, delta(paint.var_index_base, 0))
            sy = add_i16(sy, delta(paint.var_index_base, 1))
          end
          [16].pack("C") + pack_u24(8) + pack_i16(sx) + pack_i16(sy) + child
        end

        def serialize_scale_around_center(paint)
          child = serialize_paint(paint.paint)
          sx = paint.scale_x_raw
          sy = paint.scale_y_raw
          cx = paint.center_x
          cy = paint.center_y
          if paint.variable?
            base = paint.var_index_base
            sx = add_i16(sx, delta(base, 0))
            sy = add_i16(sy, delta(base, 1))
            cx = add_i16(cx, delta(base, 2))
            cy = add_i16(cy, delta(base, 3))
          end
          [18].pack("C") + pack_u24(12) + pack_i16(sx) + pack_i16(sy) +
            pack_i16(cx) + pack_i16(cy) + child
        end

        def serialize_scale_uniform(paint)
          child = serialize_paint(paint.paint)
          scale = paint.scale_raw
          scale = add_i16(scale, delta(paint.var_index_base, 0)) if paint.variable?
          [20].pack("C") + pack_u24(6) + pack_i16(scale) + child
        end

        def serialize_scale_uniform_around_center(paint)
          child = serialize_paint(paint.paint)
          scale = paint.scale_raw
          cx = paint.center_x
          cy = paint.center_y
          if paint.variable?
            base = paint.var_index_base
            scale = add_i16(scale, delta(base, 0))
            cx = add_i16(cx, delta(base, 1))
            cy = add_i16(cy, delta(base, 2))
          end
          [22].pack("C") + pack_u24(10) + pack_i16(scale) +
            pack_i16(cx) + pack_i16(cy) + child
        end

        def serialize_rotate(paint)
          child = serialize_paint(paint.paint)
          angle = paint.angle_raw
          angle = add_i16(angle, delta(paint.var_index_base, 0)) if paint.variable?
          [24].pack("C") + pack_u24(6) + pack_i16(angle) + child
        end

        def serialize_rotate_around_center(paint)
          child = serialize_paint(paint.paint)
          angle = paint.angle_raw
          cx = paint.center_x
          cy = paint.center_y
          if paint.variable?
            base = paint.var_index_base
            angle = add_i16(angle, delta(base, 0))
            cx = add_i16(cx, delta(base, 1))
            cy = add_i16(cy, delta(base, 2))
          end
          [26].pack("C") + pack_u24(10) + pack_i16(angle) +
            pack_i16(cx) + pack_i16(cy) + child
        end

        def serialize_skew(paint)
          child = serialize_paint(paint.paint)
          x_skew = paint.x_skew_angle_raw
          y_skew = paint.y_skew_angle_raw
          if paint.variable?
            base = paint.var_index_base
            x_skew = add_i16(x_skew, delta(base, 0))
            y_skew = add_i16(y_skew, delta(base, 1))
          end
          [28].pack("C") + pack_u24(8) + pack_i16(x_skew) +
            pack_i16(y_skew) + child
        end

        def serialize_skew_around_center(paint)
          child = serialize_paint(paint.paint)
          x_skew = paint.x_skew_angle_raw
          y_skew = paint.y_skew_angle_raw
          cx = paint.center_x
          cy = paint.center_y
          if paint.variable?
            base = paint.var_index_base
            x_skew = add_i16(x_skew, delta(base, 0))
            y_skew = add_i16(y_skew, delta(base, 1))
            cx = add_i16(cx, delta(base, 2))
            cy = add_i16(cy, delta(base, 3))
          end
          [30].pack("C") + pack_u24(12) + pack_i16(x_skew) +
            pack_i16(y_skew) + pack_i16(cx) + pack_i16(cy) + child
        end

        def serialize_composite(paint)
          source = serialize_paint(paint.source_paint)
          backdrop = serialize_paint(paint.backdrop_paint)
          [32].pack("C") + pack_u24(8) + [paint.composite_mode].pack("C") +
            pack_u24(8 + source.bytesize) + source + backdrop
        end

        def serialize_color_line(line)
          out = +"".b
          out << [line.extend_mode].pack("C") << pack_u16(line.stops.length)
          line.stops.each do |stop|
            out << pack_i16(stop.stop_offset_raw) <<
              pack_u16(stop.palette_index) << pack_i16(stop.alpha_raw)
          end
          out
        end

        # Resolve a VarColorLine to a static ColorLine body: stopOffset
        # (varIndexBase + 0) and alpha (varIndexBase + 1) get their scaled
        # delta (alpha clamped to [0, 1]); stops are then ordered by the
        # derived stop offset (ties keep source order).
        def serialize_var_color_line(line)
          stops = line.stops.map do |stop|
            base = stop.var_index_base
            [
              add_i16(stop.stop_offset_raw, delta(base, 0)),
              stop.palette_index,
              add_alpha(stop.alpha_raw, delta(base, 1)),
            ]
          end
          stops = stops.each_with_index
            .sort_by { |entry, index| [entry[0], index] }
            .map(&:first)
          out = +"".b
          out << [line.extend_mode].pack("C") << pack_u16(stops.length)
          stops.each do |offset, palette_index, alpha|
            out << pack_i16(offset) << pack_u16(palette_index) <<
              pack_i16(alpha)
          end
          out
        end

        # Resolve a ClipBox to its static format 1 bytes (9 bytes). A format 2
        # box expands outward: min bounds floor, max bounds ceil.
        def serialize_clip_box(clip_box)
          if clip_box.format == 2
            base = clip_box.var_index_base
            x_min = floor_i16(clip_box.x_min + delta_float(base, 0))
            y_min = floor_i16(clip_box.y_min + delta_float(base, 1))
            x_max = ceil_i16(clip_box.x_max + delta_float(base, 2))
            y_max = ceil_i16(clip_box.y_max + delta_float(base, 3))
          else
            x_min = clip_box.x_min
            y_min = clip_box.y_min
            x_max = clip_box.x_max
            y_max = clip_box.y_max
          end
          [1].pack("C") + pack_i16(x_min) + pack_i16(y_min) +
            pack_i16(x_max) + pack_i16(y_max)
        end

        # ---------- helpers ----------

        def charge_paint(count)
          @node_budget -= count
          return unless @node_budget.negative?

          raise CorruptedTableError,
                "Failed to parse COLR table: Paint graph exceeds node " \
                "budget of #{NODE_BUDGET}"
        end

        def pack_u16(value)
          [value].pack("n")
        end

        def pack_i16(value)
          [value].pack("s>")
        end

        def pack_u32(value)
          [value].pack("N")
        end

        def pack_i32(value)
          [value].pack("l>")
        end

        def pack_u24(value)
          if value.negative? || value > MAX_OFFSET24
            raise CorruptedTableError,
                  "COLR offset #{value} does not fit in Offset24"
          end

          [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF].pack("C3")
        end

        def add_i16(raw, delta)
          clamp_i16(raw + delta)
        end

        def add_u16(raw, delta)
          clamp_u16(raw + delta)
        end

        def add_i32(raw, delta)
          (raw + delta).clamp(-2_147_483_648, 2_147_483_647)
        end

        # Alpha is F2DOT14 constrained to [0, 1]; out-of-range values clamp.
        def add_alpha(raw, delta)
          (raw + delta).clamp(0, 0x4000)
        end

        def floor_i16(value)
          value.floor.clamp(-32_768, 32_767)
        end

        def ceil_i16(value)
          value.ceil.clamp(-32_768, 32_767)
        end
      end
    end
  end
end
