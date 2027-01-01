# frozen_string_literal: true

module Fontisan
  module Tables
    # COLR (Color) table parser
    #
    # The COLR table defines layered color glyphs. Version 0 associates each
    # base glyph with a list of layer records that reference a glyph ID and a
    # palette index from the CPAL table. Version 1 describes each base glyph
    # with an arbitrary paint graph: solid colors, linear/radial/sweep
    # gradients, transforms, compositing, glyph outlines, and variation
    # deltas.
    #
    # COLR Version 0 Header (14 bytes):
    # - version (uint16): Table version (0)
    # - numBaseGlyphRecords (uint16): Number of base glyphs
    # - baseGlyphRecordsOffset (uint32): Offset to base glyph records array
    # - layerRecordsOffset (uint32): Offset to layer records array
    # - numLayerRecords (uint16): Number of layer records
    #
    # COLR Version 1 Header (34 bytes) adds:
    # - baseGlyphListOffset (Offset32): BaseGlyphList table, or 0
    # - layerListOffset (Offset32): LayerList table, or 0
    # - clipListOffset (Offset32): ClipList table, or 0
    # - varIndexMapOffset (Offset32): DeltaSetIndexMap table, or 0
    # - itemVariationStoreOffset (Offset32): ItemVariationStore table, or 0
    #
    # The COLR table must be used together with the CPAL (Color Palette) table
    # which defines the actual RGB color values referenced by palette indices.
    #
    # All v1 offsets are validated against the table bounds, and paint graphs
    # are parsed with a cycle guard, a depth budget, and a node-count budget so
    # malformed or hostile tables raise CorruptedTableError instead of
    # hanging or recursing without bound.
    #
    # Reference: OpenType COLR specification
    # https://docs.microsoft.com/en-us/typography/opentype/spec/colr
    #
    # @example Reading a COLR v0 table
    #   data = font.table_data['COLR']
    #   colr = Fontisan::Tables::Colr.read(data)
    #   layers = colr.layers_for_glyph(42)
    #   puts "Glyph 42 has #{layers.length} color layers"
    #
    # @example Reading a COLR v1 paint graph
    #   colr = Fontisan::Tables::Colr.read(font.table_data['COLR'])
    #   paint = colr.paint_for_glyph(42)
    #   puts paint.format_name # => :paint_colr_layers
    #   puts paint.children.length
    class Colr < Binary::BaseRecord
      # OpenType table tag for COLR
      TAG = "COLR"

      # Paint table format names (COLR v1, PaintFormat enum 1..32).
      PAINT_FORMAT_NAMES = {
        1 => :paint_colr_layers,
        2 => :paint_solid,
        3 => :paint_var_solid,
        4 => :paint_linear_gradient,
        5 => :paint_var_linear_gradient,
        6 => :paint_radial_gradient,
        7 => :paint_var_radial_gradient,
        8 => :paint_sweep_gradient,
        9 => :paint_var_sweep_gradient,
        10 => :paint_glyph,
        11 => :paint_colr_glyph,
        12 => :paint_transform,
        13 => :paint_var_transform,
        14 => :paint_translate,
        15 => :paint_var_translate,
        16 => :paint_scale,
        17 => :paint_var_scale,
        18 => :paint_scale_around_center,
        19 => :paint_var_scale_around_center,
        20 => :paint_scale_uniform,
        21 => :paint_var_scale_uniform,
        22 => :paint_scale_uniform_around_center,
        23 => :paint_var_scale_uniform_around_center,
        24 => :paint_rotate,
        25 => :paint_var_rotate,
        26 => :paint_rotate_around_center,
        27 => :paint_var_rotate_around_center,
        28 => :paint_skew,
        29 => :paint_var_skew,
        30 => :paint_skew_around_center,
        31 => :paint_var_skew_around_center,
        32 => :paint_composite,
      }.freeze

      # CompositeMode enum names (PaintComposite).
      COMPOSITE_MODE_NAMES = {
        0 => :clear,
        1 => :src,
        2 => :dest,
        3 => :src_over,
        4 => :dest_over,
        5 => :src_in,
        6 => :dest_in,
        7 => :src_out,
        8 => :dest_out,
        9 => :src_atop,
        10 => :dest_atop,
        11 => :xor,
        12 => :plus,
        13 => :screen,
        14 => :overlay,
        15 => :darken,
        16 => :lighten,
        17 => :color_dodge,
        18 => :color_burn,
        19 => :hard_light,
        20 => :soft_light,
        21 => :difference,
        22 => :exclusion,
        23 => :multiply,
        24 => :hsl_hue,
        25 => :hsl_saturation,
        26 => :hsl_color,
        27 => :hsl_luminosity,
      }.freeze

      # ExtendMode enum names (ColorLine).
      EXTEND_MODE_NAMES = {
        0 => :pad,
        1 => :repeat,
        2 => :reflect,
      }.freeze

      # Maximum nesting depth of a paint graph.
      MAX_PAINT_DEPTH = 64

      # Maximum number of distinct paint nodes parsed for a table.
      MAX_PAINT_NODES = 100_000

      # Decoding helpers for OpenType fixed-point values used by COLR v1.
      module FixedPoint
        module_function

        # Decode a signed F2DOT14 value to a Float.
        #
        # @param raw [Integer] Signed 16-bit fixed-point value
        # @return [Float]
        def f2dot14(raw)
          signed = raw > 0x7FFF ? raw - 0x10000 : raw
          signed / 16384.0
        end

        # Decode a signed 16.16 Fixed value to a Float.
        #
        # @param raw [Integer] Signed 32-bit fixed-point value
        # @return [Float]
        def fixed(raw)
          raw / 65_536.0
        end

        # Decode an Angle (F2Dot14 fraction of a half-circle) to degrees.
        #
        # @param raw [Integer] Signed 16-bit fixed-point value
        # @return [Float] Angle in degrees
        def angle(raw)
          f2dot14(raw) * 180.0
        end

        # Decode a BiasedAngle (F2Dot14 with +1.0 bias) to degrees.
        #
        # @param raw [Integer] Signed 16-bit fixed-point value
        # @return [Float] Angle in degrees
        def biased_angle(raw)
          (f2dot14(raw) + 1.0) * 180.0
        end
      end

      # Base Glyph Record structure for COLR v0.
      #
      # Each base glyph record associates a glyph ID with its color layers.
      # Structure (6 bytes): glyph_id, first_layer_index, num_layers.
      class BaseGlyphRecord
        attr_reader :glyph_id, :first_layer_index, :num_layers

        def initialize(glyph_id:, first_layer_index:, num_layers:)
          @glyph_id = glyph_id
          @first_layer_index = first_layer_index
          @num_layers = num_layers
          freeze
        end

        def has_layers?
          num_layers.positive?
        end

        def self.read(data)
          glyph_id, first_layer_index, num_layers = data.unpack("n3")
          new(glyph_id: glyph_id, first_layer_index: first_layer_index,
              num_layers: num_layers)
        end
      end

      # Layer Record structure for COLR v0.
      #
      # Each layer record specifies a glyph and palette index.
      # Structure (4 bytes): glyph_id, palette_index.
      class LayerRecord
        FOREGROUND_COLOR = 0xFFFF

        attr_reader :glyph_id, :palette_index

        def initialize(glyph_id:, palette_index:)
          @glyph_id = glyph_id
          @palette_index = palette_index
          freeze
        end

        def uses_foreground_color?
          palette_index == FOREGROUND_COLOR
        end

        def uses_palette_color?
          !uses_foreground_color?
        end

        def self.read(data)
          glyph_id, palette_index = data.unpack("n2")
          new(glyph_id: glyph_id, palette_index: palette_index)
        end
      end

      # BaseGlyphPaintRecord (COLR v1).
      #
      # Associates a base glyph with the paint table describing its color
      # rendering. The paint offset is relative to the start of BaseGlyphList.
      class BaseGlyphPaintRecord
        attr_reader :glyph_id, :paint_offset

        def initialize(glyph_id:, paint_offset:)
          @glyph_id = glyph_id
          @paint_offset = paint_offset
          freeze
        end
      end

      # ClipBox (COLR v1), formats 1 and 2.
      #
      # Format 1 is a plain bounding box; format 2 adds a variation index base.
      class ClipBox
        attr_reader :format, :x_min, :y_min, :x_max, :y_max, :var_index_base

        def initialize(format:, x_min:, y_min:, x_max:, y_max:,
                       var_index_base: nil)
          @format = format
          @x_min = x_min
          @y_min = y_min
          @x_max = x_max
          @y_max = y_max
          @var_index_base = var_index_base
          freeze
        end

        def variable?
          format == 2
        end

        # @return [Array<Integer>] [xMin, yMin, xMax, yMax]
        def bounds
          [x_min, y_min, x_max, y_max]
        end
      end

      # ClipRecord (COLR v1), maps a glyph ID range to a ClipBox.
      class ClipRecord
        attr_reader :start_glyph_id, :end_glyph_id, :clip_box_offset,
                    :clip_box

        def initialize(start_glyph_id:, end_glyph_id:, clip_box_offset:,
                       clip_box:)
          @start_glyph_id = start_glyph_id
          @end_glyph_id = end_glyph_id
          @clip_box_offset = clip_box_offset
          @clip_box = clip_box
          freeze
        end

        def covers?(glyph_id)
          glyph_id >= start_glyph_id && glyph_id <= end_glyph_id
        end
      end

      # ClipList (COLR v1), format 1.
      class ClipList
        attr_reader :format, :clips

        alias records clips

        def initialize(format:, clips:)
          @format = format
          @clips = clips.freeze
          freeze
        end

        # Find the ClipRecord covering a glyph ID.
        #
        # @param glyph_id [Integer]
        # @return [ClipRecord, nil]
        def clip_record_for_glyph(glyph_id)
          clips.find { |clip| clip.covers?(glyph_id) }
        end

        # Find the ClipBox covering a glyph ID.
        #
        # @param glyph_id [Integer]
        # @return [ClipBox, nil]
        def clip_box_for_glyph(glyph_id)
          clip_record_for_glyph(glyph_id)&.clip_box
        end
      end

      # ColorStop (ColorLine, non-variable).
      class ColorStop
        attr_reader :stop_offset_raw, :palette_index, :alpha_raw,
                    :var_index_base

        def initialize(stop_offset_raw:, palette_index:, alpha_raw:,
                       var_index_base: nil)
          @stop_offset_raw = stop_offset_raw
          @palette_index = palette_index
          @alpha_raw = alpha_raw
          @var_index_base = var_index_base
          freeze
        end

        # @return [Float] Stop offset (F2DOT14)
        def stop_offset
          FixedPoint.f2dot14(stop_offset_raw)
        end

        # @return [Float] Stop alpha (F2DOT14)
        def alpha
          FixedPoint.f2dot14(alpha_raw)
        end

        def variable?
          !var_index_base.nil?
        end
      end

      # VarColorStop (VarColorLine), adds a variation index base.
      class VarColorStop < ColorStop
        def variable?
          true
        end
      end

      # ColorLine (COLR v1).
      class ColorLine
        attr_reader :extend_mode, :stops

        def initialize(extend_mode:, stops:)
          @extend_mode = extend_mode
          @stops = stops.freeze
          freeze
        end

        def extend_mode_name
          EXTEND_MODE_NAMES[extend_mode]
        end

        def variable?
          false
        end
      end

      # VarColorLine (COLR v1), uses VarColorStop entries.
      class VarColorLine < ColorLine
        def variable?
          true
        end
      end

      # Affine2x3 transform (COLR v1), 16.16 Fixed values.
      class Affine2x3
        attr_reader :xx_raw, :yx_raw, :xy_raw, :yy_raw, :dx_raw, :dy_raw,
                    :var_index_base

        def initialize(xx_raw:, yx_raw:, xy_raw:, yy_raw:, dx_raw:, dy_raw:,
                       var_index_base: nil)
          @xx_raw = xx_raw
          @yx_raw = yx_raw
          @xy_raw = xy_raw
          @yy_raw = yy_raw
          @dx_raw = dx_raw
          @dy_raw = dy_raw
          @var_index_base = var_index_base
          freeze
        end

        def xx
          FixedPoint.fixed(xx_raw)
        end

        def yx
          FixedPoint.fixed(yx_raw)
        end

        def xy
          FixedPoint.fixed(xy_raw)
        end

        def yy
          FixedPoint.fixed(yy_raw)
        end

        def dx
          FixedPoint.fixed(dx_raw)
        end

        def dy
          FixedPoint.fixed(dy_raw)
        end

        def variable?
          !var_index_base.nil?
        end
      end

      # VarAffine2x3 transform (COLR v1), adds a variation index base.
      class VarAffine2x3 < Affine2x3
        def variable?
          true
        end
      end

      # Base class for COLR v1 paint graph nodes.
      #
      # Every paint node exposes its integer `format`, its absolute `offset`
      # in the COLR table, `format_name`, `variable?`, and the resolved
      # `children` paint nodes (if any).
      class Paint
        attr_reader :format, :offset, :var_index_base

        def initialize(format:, offset:, var_index_base: nil)
          @format = format
          @offset = offset
          @var_index_base = var_index_base
        end

        def format_name
          PAINT_FORMAT_NAMES[format]
        end

        def variable?
          !var_index_base.nil?
        end

        # @return [Array<Paint>] Resolved child paint nodes
        def children
          [].freeze
        end
      end

      # PaintColrLayers (format 1): renders a run of paints from LayerList.
      class PaintColrLayers < Paint
        attr_reader :num_layers, :first_layer_index, :layers

        def initialize(format:, offset:, num_layers:, first_layer_index:,
                       layers:)
          super(format: format, offset: offset)
          @num_layers = num_layers
          @first_layer_index = first_layer_index
          @layers = layers.freeze
          freeze
        end

        def children
          layers
        end
      end

      # PaintSolid (format 2) / PaintVarSolid (format 3).
      class PaintSolid < Paint
        attr_reader :palette_index, :alpha_raw

        def initialize(format:, offset:, palette_index:, alpha_raw:,
                       var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @palette_index = palette_index
          @alpha_raw = alpha_raw
          freeze
        end

        def alpha
          FixedPoint.f2dot14(alpha_raw)
        end
      end

      # PaintLinearGradient (format 4) / PaintVarLinearGradient (format 5).
      class PaintLinearGradient < Paint
        attr_reader :color_line, :x0, :y0, :x1, :y1, :x2, :y2

        def initialize(format:, offset:, color_line:, x0:, y0:, x1:, y1:,
                       x2:, y2:, var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @color_line = color_line
          @x0 = x0
          @y0 = y0
          @x1 = x1
          @y1 = y1
          @x2 = x2
          @y2 = y2
          freeze
        end
      end

      # PaintRadialGradient (format 6) / PaintVarRadialGradient (format 7).
      class PaintRadialGradient < Paint
        attr_reader :color_line, :x0, :y0, :radius0, :x1, :y1, :radius1

        def initialize(format:, offset:, color_line:, x0:, y0:, radius0:,
                       x1:, y1:, radius1:, var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @color_line = color_line
          @x0 = x0
          @y0 = y0
          @radius0 = radius0
          @x1 = x1
          @y1 = y1
          @radius1 = radius1
          freeze
        end
      end

      # PaintSweepGradient (format 8) / PaintVarSweepGradient (format 9).
      class PaintSweepGradient < Paint
        attr_reader :color_line, :center_x, :center_y, :start_angle_raw,
                    :end_angle_raw

        def initialize(format:, offset:, color_line:, center_x:, center_y:,
                       start_angle_raw:, end_angle_raw:, var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @color_line = color_line
          @center_x = center_x
          @center_y = center_y
          @start_angle_raw = start_angle_raw
          @end_angle_raw = end_angle_raw
          freeze
        end

        # @return [Float] Start angle in degrees (biased F2DOT14)
        def start_angle
          FixedPoint.biased_angle(start_angle_raw)
        end

        # @return [Float] End angle in degrees (biased F2DOT14)
        def end_angle
          FixedPoint.biased_angle(end_angle_raw)
        end
      end

      # PaintGlyph (format 10): fills a glyph outline with a child paint.
      class PaintGlyph < Paint
        attr_reader :glyph_id, :paint

        def initialize(format:, offset:, glyph_id:, paint:)
          super(format: format, offset: offset)
          @glyph_id = glyph_id
          @paint = paint
          freeze
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintColrGlyph (format 11): reuses another base glyph's paint graph.
      class PaintColrGlyph < Paint
        attr_reader :glyph_id, :paint

        def initialize(format:, offset:, glyph_id:, paint:)
          super(format: format, offset: offset)
          @glyph_id = glyph_id
          @paint = paint
          freeze
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintTransform (format 12) / PaintVarTransform (format 13).
      class PaintTransform < Paint
        attr_reader :paint, :transform

        def initialize(format:, offset:, paint:, transform:)
          super(format: format, offset: offset)
          @paint = paint
          @transform = transform
          freeze
        end

        # Variation index base stored in the (Var)Affine2x3 transform
        def var_index_base
          transform.var_index_base
        end

        def variable?
          !var_index_base.nil?
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintTranslate (format 14) / PaintVarTranslate (format 15).
      class PaintTranslate < Paint
        attr_reader :paint, :dx, :dy

        def initialize(format:, offset:, paint:, dx:, dy:,
                       var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @paint = paint
          @dx = dx
          @dy = dy
          freeze
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintScale (format 16) / PaintVarScale (format 17).
      class PaintScale < Paint
        attr_reader :paint, :scale_x_raw, :scale_y_raw

        def initialize(format:, offset:, paint:, scale_x_raw:, scale_y_raw:,
                       var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @paint = paint
          @scale_x_raw = scale_x_raw
          @scale_y_raw = scale_y_raw
          freeze
        end

        def scale_x
          FixedPoint.f2dot14(scale_x_raw)
        end

        def scale_y
          FixedPoint.f2dot14(scale_y_raw)
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintScaleAroundCenter (format 18) / Var variant (format 19).
      class PaintScaleAroundCenter < Paint
        attr_reader :paint, :scale_x_raw, :scale_y_raw, :center_x, :center_y

        def initialize(format:, offset:, paint:, scale_x_raw:, scale_y_raw:,
                       center_x:, center_y:, var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @paint = paint
          @scale_x_raw = scale_x_raw
          @scale_y_raw = scale_y_raw
          @center_x = center_x
          @center_y = center_y
          freeze
        end

        def scale_x
          FixedPoint.f2dot14(scale_x_raw)
        end

        def scale_y
          FixedPoint.f2dot14(scale_y_raw)
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintScaleUniform (format 20) / PaintVarScaleUniform (format 21).
      class PaintScaleUniform < Paint
        attr_reader :paint, :scale_raw

        def initialize(format:, offset:, paint:, scale_raw:,
                       var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @paint = paint
          @scale_raw = scale_raw
          freeze
        end

        def scale
          FixedPoint.f2dot14(scale_raw)
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintScaleUniformAroundCenter (format 22) / Var variant (format 23).
      class PaintScaleUniformAroundCenter < Paint
        attr_reader :paint, :scale_raw, :center_x, :center_y

        def initialize(format:, offset:, paint:, scale_raw:, center_x:,
                       center_y:, var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @paint = paint
          @scale_raw = scale_raw
          @center_x = center_x
          @center_y = center_y
          freeze
        end

        def scale
          FixedPoint.f2dot14(scale_raw)
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintRotate (format 24) / PaintVarRotate (format 25).
      class PaintRotate < Paint
        attr_reader :paint, :angle_raw

        def initialize(format:, offset:, paint:, angle_raw:,
                       var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @paint = paint
          @angle_raw = angle_raw
          freeze
        end

        def angle
          FixedPoint.angle(angle_raw)
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintRotateAroundCenter (format 26) / Var variant (format 27).
      class PaintRotateAroundCenter < Paint
        attr_reader :paint, :angle_raw, :center_x, :center_y

        def initialize(format:, offset:, paint:, angle_raw:, center_x:,
                       center_y:, var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @paint = paint
          @angle_raw = angle_raw
          @center_x = center_x
          @center_y = center_y
          freeze
        end

        def angle
          FixedPoint.angle(angle_raw)
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintSkew (format 28) / PaintVarSkew (format 29).
      class PaintSkew < Paint
        attr_reader :paint, :x_skew_angle_raw, :y_skew_angle_raw

        def initialize(format:, offset:, paint:, x_skew_angle_raw:,
                       y_skew_angle_raw:, var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @paint = paint
          @x_skew_angle_raw = x_skew_angle_raw
          @y_skew_angle_raw = y_skew_angle_raw
          freeze
        end

        def x_skew_angle
          FixedPoint.angle(x_skew_angle_raw)
        end

        def y_skew_angle
          FixedPoint.angle(y_skew_angle_raw)
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintSkewAroundCenter (format 30) / Var variant (format 31).
      class PaintSkewAroundCenter < Paint
        attr_reader :paint, :x_skew_angle_raw, :y_skew_angle_raw, :center_x,
                    :center_y

        def initialize(format:, offset:, paint:, x_skew_angle_raw:,
                       y_skew_angle_raw:, center_x:, center_y:,
                       var_index_base: nil)
          super(format: format, offset: offset,
                var_index_base: var_index_base)
          @paint = paint
          @x_skew_angle_raw = x_skew_angle_raw
          @y_skew_angle_raw = y_skew_angle_raw
          @center_x = center_x
          @center_y = center_y
          freeze
        end

        def x_skew_angle
          FixedPoint.angle(x_skew_angle_raw)
        end

        def y_skew_angle
          FixedPoint.angle(y_skew_angle_raw)
        end

        def children
          paint ? [paint] : []
        end
      end

      # PaintComposite (format 32): composites source over backdrop.
      class PaintComposite < Paint
        attr_reader :source_paint, :composite_mode, :backdrop_paint

        alias source source_paint
        alias backdrop backdrop_paint

        def initialize(format:, offset:, source_paint:, composite_mode:,
                       backdrop_paint:)
          super(format: format, offset: offset)
          @source_paint = source_paint
          @composite_mode = composite_mode
          @backdrop_paint = backdrop_paint
          freeze
        end

        def composite_mode_name
          COMPOSITE_MODE_NAMES[composite_mode]
        end

        def children
          [source_paint, backdrop_paint].compact
        end
      end

      # @return [Integer] COLR version (0 or 1)
      attr_reader :version

      # @return [Integer] Number of base glyph records (v0)
      attr_reader :num_base_glyph_records

      # @return [Integer] Offset to base glyph records array (v0)
      attr_reader :base_glyph_records_offset

      # @return [Integer] Offset to layer records array (v0)
      attr_reader :layer_records_offset

      # @return [Integer] Number of layer records (v0)
      attr_reader :num_layer_records

      # @return [Integer, nil] Offset to BaseGlyphList (v1)
      attr_reader :base_glyph_list_offset

      # @return [Integer, nil] Offset to LayerList (v1)
      attr_reader :layer_list_offset

      # @return [Integer, nil] Offset to ClipList (v1)
      attr_reader :clip_list_offset

      # @return [Integer, nil] Offset to DeltaSetIndexMap (v1)
      attr_reader :var_index_map_offset

      # @return [Integer, nil] Offset to ItemVariationStore (v1)
      attr_reader :item_variation_store_offset

      # @return [String] Raw binary data for the entire COLR table
      attr_reader :raw_data

      # @return [Array<BaseGlyphRecord>] Parsed v0 base glyph records
      attr_reader :base_glyph_records

      # @return [Array<LayerRecord>] Parsed v0 layer records
      attr_reader :layer_records

      # @return [Array<BaseGlyphPaintRecord>] Parsed v1 base glyph paints
      attr_reader :base_glyph_paint_records

      # @return [Array<Integer>] Parsed v1 LayerList paint offsets
      attr_reader :layer_list_offsets

      # @return [ClipList, nil] Parsed v1 ClipList
      attr_reader :clip_list

      # Override read to parse COLR structure
      #
      # @param io [IO, String, nil] Binary data to read
      # @return [Colr] Parsed COLR table
      def self.read(io)
        colr = new
        return colr if io.nil?

        data = io.is_a?(String) ? io : io.read
        colr.parse!(data)
        colr
      end

      # Parse the COLR table structure
      #
      # @param data [String] Binary data for the COLR table
      # @raise [CorruptedTableError] If COLR structure is invalid
      def parse!(data)
        @raw_data = data
        @base_glyph_paint_records = []
        @layer_list_offsets = []
        @clip_list = nil
        @base_glyph_paints = {}
        @base_glyph_paint_records_by_glyph = {}
        @layer_paints = {}

        parse_header
        validate_header!

        parse_base_glyph_records
        parse_layer_records

        parse_v1_tables if version == 1
      rescue StandardError => e
        raise CorruptedTableError, "Failed to parse COLR table: #{e.message}"
      end

      # Get color layers for a specific glyph ID (COLR v0)
      #
      # Returns an array of LayerRecord objects for the specified glyph.
      # Returns empty array if glyph has no color layers.
      #
      # @param glyph_id [Integer] Glyph ID to look up
      # @return [Array<LayerRecord>] Array of layer records for this glyph
      def layers_for_glyph(glyph_id)
        # Find base glyph record for this glyph ID
        base_record = find_base_glyph_record(glyph_id)
        return [] unless base_record

        # Extract layers for this glyph
        first_index = base_record.first_layer_index
        num_layers = base_record.num_layers

        return [] if num_layers.zero?

        # Return slice of layer records
        layer_records[first_index, num_layers] || []
      end

      # Get the parsed paint graph root for a glyph (COLR v1)
      #
      # Returns nil for COLR v0 tables, glyphs not present in BaseGlyphList,
      # or glyphs whose only color data is v0 base glyph records.
      #
      # @param glyph_id [Integer] Glyph ID to look up
      # @return [Paint, nil] Root paint node for this glyph
      def paint_for_glyph(glyph_id)
        return nil unless version == 1

        @base_glyph_paints[glyph_id]
      end

      # Get the parsed paint graph for a LayerList entry (COLR v1)
      #
      # Returns nil for COLR v0 tables or an out-of-range index. The entry is
      # resolved on demand under the same depth, cycle and node-count guards
      # as the base glyph paint graphs.
      #
      # @param index [Integer] LayerList index
      # @return [Paint, nil] Root paint node for the layer
      def paint_for_layer(index)
        return nil unless version == 1 && index >= 0
        return nil if index >= layer_list_offsets.length

        @layer_paints ||= {}
        return @layer_paints[index] if @layer_paints.key?(index)

        absolute = layer_list_offset + layer_list_offsets[index]
        @paint_cache = {}
        @paint_node_count = 0
        begin
          @layer_paints[index] = parse_paint_at(absolute, depth: 0, stack: {})
        ensure
          @paint_cache = nil
        end
      end

      # Look up the BaseGlyphPaintRecord for a glyph (COLR v1)
      #
      # @param glyph_id [Integer]
      # @return [BaseGlyphPaintRecord, nil]
      def base_glyph_paint_record(glyph_id)
        return nil unless version == 1

        @base_glyph_paint_records.find { |record| record.glyph_id == glyph_id }
      end

      # Find the ClipBox covering a glyph (COLR v1)
      #
      # @param glyph_id [Integer]
      # @return [ClipBox, nil]
      def clip_box_for_glyph(glyph_id)
        return nil unless version == 1 && clip_list

        clip_list.clip_box_for_glyph(glyph_id)
      end

      # Whether the table references an ItemVariationStore (COLR v1)
      def has_item_variation_store?
        version == 1 && item_variation_store_offset.to_i.positive?
      end

      # Whether the table references a DeltaSetIndexMap (COLR v1)
      def has_var_index_map?
        version == 1 && var_index_map_offset.to_i.positive?
      end

      # Check if COLR table has color data for a specific glyph
      #
      # Considers both COLR v0 base glyph records and COLR v1 paint records.
      #
      # @param glyph_id [Integer] Glyph ID to check
      # @return [Boolean] True if glyph has color data
      def has_color_glyph?(glyph_id)
        return true unless layers_for_glyph(glyph_id).empty?

        version == 1 && !paint_for_glyph(glyph_id).nil?
      end

      alias has_color? has_color_glyph?

      # Get all glyph IDs that have color data
      #
      # @return [Array<Integer>] Array of glyph IDs with color data
      def color_glyph_ids
        ids = base_glyph_records.map(&:glyph_id)
        ids |= base_glyph_paint_records.map(&:glyph_id) if version == 1
        ids
      end

      # Get the number of color glyphs in this table
      #
      # @return [Integer] Number of color glyphs
      def num_color_glyphs
        return num_base_glyph_records unless version == 1

        color_glyph_ids.length
      end

      # Validate the COLR table structure
      #
      # @return [Boolean] True if valid
      def valid?
        return false if version.nil?
        return false unless [0, 1].include?(version)
        return false if num_base_glyph_records.nil? || num_base_glyph_records.negative?
        return false if num_layer_records.nil? || num_layer_records.negative?
        return false unless base_glyph_records
        return false unless layer_records

        if version == 1
          return false if base_glyph_paint_records.nil?
          return false if layer_list_offsets.nil?
        end

        true
      end

      # Validate COLR structure and its references against +num_glyphs+
      # (maxp.numGlyphs) and +palette_entries+ (CPAL.numPaletteEntries, nil
      # when there is no readable CPAL).
      #
      # Reports glyph IDs at or past num_glyphs, palette indices at or past
      # palette_entries (0xFFFF is the text foreground colour and valid), base
      # glyph layer ranges past the layer records, base glyph / base glyph
      # paint / clip records not in increasing glyph ID order, paint graphs and
      # LayerList entries that fail to resolve, varIndexBase sequences that
      # overflow u32, and malformed or overlapping clip ranges. Exact
      # duplicates are reported once. Message text and locations mirror the
      # Rust engine's `Colr::validate_references`.
      #
      # @param num_glyphs [Integer] maxp.numGlyphs
      # @param palette_entries [Integer, nil] CPAL.numPaletteEntries
      # @return [Array<Hash>] each { location:, message: } for a problem found;
      #   locations are colr.glyph_id, colr.palette_index, colr.var_index,
      #   colr.paint, colr.clip and colr.order (the strict_spec locations)
      def validate_references(num_glyphs:, palette_entries: nil)
        ReferenceValidator.new(self, num_glyphs, palette_entries).run
      end

      # Validates the COLR references of one table (used by
      # {#validate_references}).
      class ReferenceValidator
        # Paint varIndexBase field counts (COLR v1 base/sequence scheme).
        VAR_FIELD_COUNTS = {
          3 => 1, 5 => 6, 7 => 6, 9 => 4, 13 => 6, 15 => 2, 17 => 2, 19 => 4,
          21 => 1, 23 => 3, 25 => 1, 27 => 3, 29 => 2, 31 => 4
        }.freeze

        def initialize(colr, num_glyphs, palette_entries)
          @colr = colr
          @num_glyphs = num_glyphs
          @palette_entries = palette_entries
          @issues = []
          @seen = {}
          # Paint offsets already walked: the parser caches by offset, so a
          # shared paint node is one object reachable from several paths.
          @visited_paints = {}
        end

        # @return [Array<Hash>] the issues found
        def run
          validate_base_glyph_records
          validate_layer_records
          validate_v1 if @colr.version == 1
          @issues
        end

        private

        def push(location, message)
          key = [location, message]
          return if @seen[key]

          @seen[key] = true
          @issues << { location: location, message: message }
        end

        def glyph(glyph_id, what)
          return if glyph_id < @num_glyphs

          push("colr.glyph_id",
               "COLR: #{what}: glyph #{glyph_id} >= numGlyphs #{@num_glyphs}")
        end

        def palette(palette_index, what)
          return if palette_index == 0xFFFF
          return if @palette_entries.nil? || palette_index < @palette_entries

          push("colr.palette_index",
               "COLR: #{what}: palette index #{palette_index} >= " \
               "numPaletteEntries #{@palette_entries}")
        end

        def var_index(base, count, what)
          return if base.nil? || base == 0xFFFF_FFFF || count.zero?
          return if base + (count - 1) <= 0xFFFF_FFFF

          push("colr.var_index",
               "COLR: #{what}: varIndexBase #{base} + #{count} overflows u32")
        end

        def validate_base_glyph_records
          prev = nil
          @colr.base_glyph_records.each_with_index do |record, index|
            what = "baseGlyphRecords[#{index}]"
            glyph(record.glyph_id, what)
            if prev && record.glyph_id <= prev
              push("colr.order",
                   "COLR: #{what}: glyph #{record.glyph_id} is not in " \
                   "increasing glyph ID order")
            end
            prev = record.glyph_id
            finish = record.first_layer_index + record.num_layers
            next unless finish > @colr.layer_records.length

            push("colr.paint",
                 "COLR: #{what}: layer range #{record.first_layer_index}.." \
                 "#{finish} exceeds #{@colr.layer_records.length} layer records")
          end
        end

        def validate_layer_records
          @colr.layer_records.each_with_index do |layer, index|
            what = "layerRecords[#{index}]"
            glyph(layer.glyph_id, what)
            palette(layer.palette_index, what)
          end
        end

        def validate_v1
          validate_base_glyph_paint_records
          validate_layer_list
          validate_clip_list
        end

        def validate_base_glyph_paint_records
          prev = nil
          @colr.base_glyph_paint_records.each_with_index do |record, index|
            what = "baseGlyphPaintRecords[#{index}]"
            glyph(record.glyph_id, what)
            if prev && record.glyph_id <= prev
              push("colr.order",
                   "COLR: #{what}: glyph #{record.glyph_id} is not in " \
                   "increasing glyph ID order")
            end
            prev = record.glyph_id
            begin
              walk_paint(@colr.paint_for_glyph(record.glyph_id),
                         record.glyph_id, 0)
            rescue StandardError => e
              push("colr.paint",
                   "COLR: glyph #{record.glyph_id} paint: #{e.message}")
            end
          end
        end

        def validate_layer_list
          @colr.layer_list_offsets.each_index do |index|
            @colr.paint_for_layer(index)
          rescue StandardError => e
            push("colr.paint",
                 "COLR: LayerList[#{index}] paint: #{e.message}")
          end
        end

        def validate_clip_list
          clip_list = @colr.clip_list
          return unless clip_list

          prev = nil
          clip_list.clips.each_with_index do |record, index|
            if record.start_glyph_id > record.end_glyph_id
              push("colr.clip",
                   "COLR: ClipList[#{index}]: range #{record.start_glyph_id}.." \
                   "#{record.end_glyph_id} is reversed")
            end
            if prev
              prev_start, prev_end = prev
              if record.start_glyph_id < prev_start
                push("colr.order",
                     "COLR: ClipList[#{index}]: startGlyphID " \
                     "#{record.start_glyph_id} is not in increasing order")
              elsif record.start_glyph_id <= prev_end
                push("colr.clip",
                     "COLR: ClipList[#{index}]: range " \
                     "#{record.start_glyph_id}..#{record.end_glyph_id} " \
                     "overlaps the previous range #{prev_start}..#{prev_end}")
              end
            end
            box = record.clip_box
            if box && box.format == 2
              var_index(box.var_index_base, 4, "ClipList[#{index}] ClipBox")
            end
            prev = [record.start_glyph_id, record.end_glyph_id]
          end
        end

        def walk_color_line(line, what)
          line.stops.each_with_index do |stop, index|
            stop_what = "#{what} stop #{index}"
            palette(stop.palette_index, stop_what)
            var_index(stop.var_index_base, 2, stop_what)
          end
        end

        def walk_paint(paint, base_gid, depth)
          return if depth > Colr::MAX_PAINT_DEPTH
          return unless paint
          return if @visited_paints[paint.offset]

          @visited_paints[paint.offset] = true
          what = "glyph #{base_gid} paint format #{paint.format}"
          count = VAR_FIELD_COUNTS[paint.format]
          var_index(paint.var_index_base, count, what) if count
          case paint
          when Colr::PaintColrLayers
            paint.layers.each do |layer|
              walk_paint(layer, base_gid, depth + 1)
            end
          when Colr::PaintSolid
            palette(paint.palette_index, what)
          when Colr::PaintLinearGradient, Colr::PaintRadialGradient,
               Colr::PaintSweepGradient
            walk_color_line(paint.color_line, what)
          when Colr::PaintGlyph
            glyph(paint.glyph_id, what)
            walk_paint(paint.paint, base_gid, depth + 1)
          when Colr::PaintColrGlyph
            glyph(paint.glyph_id, what)
          when Colr::PaintTransform, Colr::PaintTranslate, Colr::PaintScale,
               Colr::PaintScaleAroundCenter, Colr::PaintScaleUniform,
               Colr::PaintScaleUniformAroundCenter, Colr::PaintRotate,
               Colr::PaintRotateAroundCenter, Colr::PaintSkew,
               Colr::PaintSkewAroundCenter
            walk_paint(paint.paint, base_gid, depth + 1)
          when Colr::PaintComposite
            walk_paint(paint.source_paint, base_gid, depth + 1)
            walk_paint(paint.backdrop_paint, base_gid, depth + 1)
          end
        end
      end

      private

      # Parse COLR header (14 bytes for v0, 34 bytes for v1)
      def parse_header
        @version = read_uint16(0, "version")
        @num_base_glyph_records = read_uint16(2, "numBaseGlyphRecords")
        @base_glyph_records_offset = read_uint32(4, "baseGlyphRecordsOffset")
        @layer_records_offset = read_uint32(8, "layerRecordsOffset")
        @num_layer_records = read_uint16(12, "numLayerRecords")
        return unless @version == 1

        @base_glyph_list_offset = read_uint32(14, "baseGlyphListOffset")
        @layer_list_offset = read_uint32(18, "layerListOffset")
        @clip_list_offset = read_uint32(22, "clipListOffset")
        @var_index_map_offset = read_uint32(26, "varIndexMapOffset")
        @item_variation_store_offset = read_uint32(30, "itemVariationStoreOffset")
      end

      # Validate header values
      #
      # @raise [CorruptedTableError] If validation fails
      def validate_header!
        unless [0, 1].include?(version)
          raise CorruptedTableError,
                "Unsupported COLR version: #{version} (only versions 0 and 1 supported)"
        end

        if num_base_glyph_records.negative?
          raise CorruptedTableError,
                "Invalid numBaseGlyphRecords: #{num_base_glyph_records}"
        end

        if num_layer_records.negative?
          raise CorruptedTableError,
                "Invalid numLayerRecords: #{num_layer_records}"
        end
      end

      # Parse v0 base glyph records array
      def parse_base_glyph_records
        @base_glyph_records = []
        return if num_base_glyph_records.zero?

        ensure_bytes!(base_glyph_records_offset,
                      num_base_glyph_records * 6, "baseGlyphRecords")

        @base_glyph_records = Array.new(num_base_glyph_records) do |i|
          offset = base_glyph_records_offset + (i * 6)
          BaseGlyphRecord.new(
            glyph_id: read_uint16(offset, "BaseGlyphRecord"),
            first_layer_index: read_uint16(offset + 2, "BaseGlyphRecord"),
            num_layers: read_uint16(offset + 4, "BaseGlyphRecord"),
          )
        end
      end

      # Parse v0 layer records array
      def parse_layer_records
        @layer_records = []
        return if num_layer_records.zero?

        ensure_bytes!(layer_records_offset,
                      num_layer_records * 4, "layerRecords")

        @layer_records = Array.new(num_layer_records) do |i|
          offset = layer_records_offset + (i * 4)
          LayerRecord.new(
            glyph_id: read_uint16(offset, "LayerRecord"),
            palette_index: read_uint16(offset + 2, "LayerRecord"),
          )
        end
      end

      # Parse all COLR v1 structures and resolve paint graphs
      def parse_v1_tables
        @paint_cache = {}
        @paint_node_count = 0

        parse_base_glyph_list if base_glyph_list_offset.positive?
        parse_layer_list if layer_list_offset.positive?
        parse_clip_list if clip_list_offset.positive?
        validate_variation_offsets!
        resolve_base_glyph_paints

        @paint_cache = nil
      end

      # Parse v1 BaseGlyphList
      def parse_base_glyph_list
        offset = base_glyph_list_offset
        count = read_uint32(offset, "BaseGlyphList")
        ensure_bytes!(offset + 4, count * 6,
                      "BaseGlyphList.baseGlyphPaintRecords")

        @base_glyph_paint_records = Array.new(count) do |i|
          record_offset = offset + 4 + (i * 6)
          glyph_id = read_uint16(record_offset, "BaseGlyphPaintRecord")
          paint_offset = read_uint32(record_offset + 2, "BaseGlyphPaintRecord")
          if paint_offset.zero?
            raise CorruptedTableError,
                  "Invalid BaseGlyphPaintRecord paint offset: 0 (glyph #{glyph_id})"
          end

          BaseGlyphPaintRecord.new(glyph_id: glyph_id,
                                   paint_offset: paint_offset)
        end

        @base_glyph_paint_records.each do |record|
          absolute = base_glyph_list_offset + record.paint_offset
          @base_glyph_paint_records_by_glyph[record.glyph_id] ||= absolute
        end
      end

      # Parse v1 LayerList
      def parse_layer_list
        offset = layer_list_offset
        count = read_uint32(offset, "LayerList")
        ensure_bytes!(offset + 4, count * 4, "LayerList.paintOffsets")

        @layer_list_offsets = Array.new(count) do |i|
          read_uint32(offset + 4 + (i * 4), "LayerList.paintOffset")
        end
      end

      # Parse v1 ClipList (format 1) and its ClipBoxes
      def parse_clip_list
        offset = clip_list_offset
        format = read_uint8(offset, "ClipList")
        unless format == 1
          raise CorruptedTableError,
                "Unsupported ClipList format: #{format} (only format 1 supported)"
        end

        count = read_uint32(offset + 1, "ClipList")
        ensure_bytes!(offset + 5, count * 7, "ClipList.clips")

        clips = Array.new(count) do |i|
          record_offset = offset + 5 + (i * 7)
          start_glyph_id = read_uint16(record_offset, "ClipRecord")
          end_glyph_id = read_uint16(record_offset + 2, "ClipRecord")
          clip_box_offset = read_uint24(record_offset + 4, "ClipRecord")
          if start_glyph_id > end_glyph_id
            raise CorruptedTableError,
                  "Invalid ClipRecord glyph range: #{start_glyph_id}..#{end_glyph_id}"
          end
          if clip_box_offset.zero?
            raise CorruptedTableError, "Invalid ClipBox offset: 0"
          end

          ClipRecord.new(
            start_glyph_id: start_glyph_id,
            end_glyph_id: end_glyph_id,
            clip_box_offset: clip_box_offset,
            clip_box: parse_clip_box(offset + clip_box_offset),
          )
        end

        @clip_list = ClipList.new(format: format, clips: clips)
      end

      # Parse a ClipBox (format 1 or 2)
      def parse_clip_box(offset)
        format = read_uint8(offset, "ClipBox")
        unless [1, 2].include?(format)
          raise CorruptedTableError, "Unsupported ClipBox format: #{format}"
        end

        x_min = read_int16(offset + 1, "ClipBox")
        y_min = read_int16(offset + 3, "ClipBox")
        x_max = read_int16(offset + 5, "ClipBox")
        y_max = read_int16(offset + 7, "ClipBox")
        var_index_base = format == 2 ? read_uint32(offset + 9, "ClipBox") : nil

        ClipBox.new(format: format, x_min: x_min, y_min: y_min,
                    x_max: x_max, y_max: y_max,
                    var_index_base: var_index_base)
      end

      # Validate optional v1 variation table offsets
      def validate_variation_offsets!
        validate_optional_offset!(var_index_map_offset, "DeltaSetIndexMap")
        validate_optional_offset!(item_variation_store_offset,
                                  "ItemVariationStore")
      end

      def validate_optional_offset!(offset, name)
        return if offset.nil? || offset.zero?
        return if offset < data_size

        raise CorruptedTableError,
              "Invalid #{name} offset: #{offset} (table size #{data_size})"
      end

      # Resolve every base glyph paint graph eagerly
      def resolve_base_glyph_paints
        @base_glyph_paint_records.each do |record|
          absolute = base_glyph_list_offset + record.paint_offset
          @base_glyph_paints[record.glyph_id] =
            parse_paint_at(absolute, depth: 0, stack: {})
        end
      end

      # Parse the paint table at an absolute offset
      #
      # @param offset [Integer] Absolute offset in the COLR table
      # @param depth [Integer] Current paint graph depth
      # @param stack [Hash] Set of paint offsets currently being resolved
      # @return [Paint]
      def parse_paint_at(offset, depth:, stack:)
        if depth > MAX_PAINT_DEPTH
          raise CorruptedTableError,
                "Paint graph exceeds maximum depth (#{MAX_PAINT_DEPTH})"
        end
        unless offset >= 0 && offset < data_size
          raise CorruptedTableError,
                "Paint offset out of bounds: #{offset} (table size #{data_size})"
        end
        if stack.key?(offset)
          raise CorruptedTableError,
                "Cyclic paint graph reference at offset #{offset}"
        end

        cached = @paint_cache[offset]
        return cached if cached

        @paint_node_count += 1
        if @paint_node_count > MAX_PAINT_NODES
          raise CorruptedTableError,
                "Paint graph exceeds maximum node count (#{MAX_PAINT_NODES})"
        end

        stack[offset] = true
        paint = parse_paint_fields(offset, depth, stack)
        stack.delete(offset)
        @paint_cache[offset] = paint
      end

      # Dispatch on the Paint table format byte
      def parse_paint_fields(offset, depth, stack)
        format = read_uint8(offset, "Paint")
        case format
        when 1 then parse_paint_colr_layers(offset, format, depth, stack)
        when 2, 3 then parse_paint_solid(offset, format)
        when 4, 5 then parse_paint_linear_gradient(offset, format)
        when 6, 7 then parse_paint_radial_gradient(offset, format)
        when 8, 9 then parse_paint_sweep_gradient(offset, format)
        when 10 then parse_paint_glyph(offset, format, depth, stack)
        when 11 then parse_paint_colr_glyph(offset, format, depth, stack)
        when 12, 13 then parse_paint_transform(offset, format, depth, stack)
        when 14, 15 then parse_paint_translate(offset, format, depth, stack)
        when 16, 17 then parse_paint_scale(offset, format, depth, stack)
        when 18, 19 then parse_paint_scale_around_center(offset, format, depth, stack)
        when 20, 21 then parse_paint_scale_uniform(offset, format, depth, stack)
        when 22, 23 then parse_paint_scale_uniform_around_center(offset, format, depth, stack)
        when 24, 25 then parse_paint_rotate(offset, format, depth, stack)
        when 26, 27 then parse_paint_rotate_around_center(offset, format, depth, stack)
        when 28, 29 then parse_paint_skew(offset, format, depth, stack)
        when 30, 31 then parse_paint_skew_around_center(offset, format, depth, stack)
        when 32 then parse_paint_composite(offset, format, depth, stack)
        else
          raise CorruptedTableError, "Unsupported paint format: #{format}"
        end
      end

      # PaintColrLayers (format 1)
      def parse_paint_colr_layers(offset, format, depth, stack)
        num_layers = read_uint8(offset + 1, "PaintColrLayers")
        first_layer_index = read_uint32(offset + 2, "PaintColrLayers")
        if num_layers.positive? &&
            first_layer_index + num_layers > layer_list_offsets.length
          raise CorruptedTableError,
                "PaintColrLayers layer range out of bounds: " \
                "first=#{first_layer_index}, count=#{num_layers}, " \
                "layerList size=#{layer_list_offsets.length}"
        end

        layers = Array.new(num_layers) do |i|
          resolve_layer_paint(first_layer_index + i, depth, stack)
        end

        PaintColrLayers.new(format: format, offset: offset,
                            num_layers: num_layers,
                            first_layer_index: first_layer_index,
                            layers: layers)
      end

      # PaintSolid (format 2) / PaintVarSolid (format 3)
      def parse_paint_solid(offset, format)
        palette_index = read_uint16(offset + 1, "PaintSolid")
        alpha_raw = read_int16(offset + 3, "PaintSolid")
        var_index_base = format == 3 ? read_uint32(offset + 5, "PaintVarSolid") : nil

        PaintSolid.new(format: format, offset: offset,
                       palette_index: palette_index, alpha_raw: alpha_raw,
                       var_index_base: var_index_base)
      end

      # PaintLinearGradient (format 4) / var (format 5)
      def parse_paint_linear_gradient(offset, format)
        variable = format == 5
        color_line = parse_gradient_color_line(offset, format, "PaintLinearGradient")
        x0 = read_int16(offset + 4, "PaintLinearGradient")
        y0 = read_int16(offset + 6, "PaintLinearGradient")
        x1 = read_int16(offset + 8, "PaintLinearGradient")
        y1 = read_int16(offset + 10, "PaintLinearGradient")
        x2 = read_int16(offset + 12, "PaintLinearGradient")
        y2 = read_int16(offset + 14, "PaintLinearGradient")
        var_index_base = variable ? read_uint32(offset + 16, "PaintVarLinearGradient") : nil

        PaintLinearGradient.new(format: format, offset: offset,
                                color_line: color_line,
                                x0: x0, y0: y0, x1: x1, y1: y1, x2: x2, y2: y2,
                                var_index_base: var_index_base)
      end

      # PaintRadialGradient (format 6) / var (format 7)
      def parse_paint_radial_gradient(offset, format)
        variable = format == 7
        color_line = parse_gradient_color_line(offset, format, "PaintRadialGradient")
        x0 = read_int16(offset + 4, "PaintRadialGradient")
        y0 = read_int16(offset + 6, "PaintRadialGradient")
        radius0 = read_uint16(offset + 8, "PaintRadialGradient")
        x1 = read_int16(offset + 10, "PaintRadialGradient")
        y1 = read_int16(offset + 12, "PaintRadialGradient")
        radius1 = read_uint16(offset + 14, "PaintRadialGradient")
        var_index_base = variable ? read_uint32(offset + 16, "PaintVarRadialGradient") : nil

        PaintRadialGradient.new(format: format, offset: offset,
                                color_line: color_line,
                                x0: x0, y0: y0, radius0: radius0,
                                x1: x1, y1: y1, radius1: radius1,
                                var_index_base: var_index_base)
      end

      # PaintSweepGradient (format 8) / var (format 9)
      def parse_paint_sweep_gradient(offset, format)
        variable = format == 9
        color_line = parse_gradient_color_line(offset, format, "PaintSweepGradient")
        center_x = read_int16(offset + 4, "PaintSweepGradient")
        center_y = read_int16(offset + 6, "PaintSweepGradient")
        start_angle_raw = read_int16(offset + 8, "PaintSweepGradient")
        end_angle_raw = read_int16(offset + 10, "PaintSweepGradient")
        var_index_base = variable ? read_uint32(offset + 12, "PaintVarSweepGradient") : nil

        PaintSweepGradient.new(format: format, offset: offset,
                               color_line: color_line,
                               center_x: center_x, center_y: center_y,
                               start_angle_raw: start_angle_raw,
                               end_angle_raw: end_angle_raw,
                               var_index_base: var_index_base)
      end

      # PaintGlyph (format 10)
      def parse_paint_glyph(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintGlyph")
        glyph_id = read_uint16(offset + 4, "PaintGlyph")
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintGlyph paint")

        PaintGlyph.new(format: format, offset: offset, glyph_id: glyph_id,
                       paint: child)
      end

      # PaintColrGlyph (format 11)
      def parse_paint_colr_glyph(offset, format, depth, stack)
        glyph_id = read_uint16(offset + 1, "PaintColrGlyph")
        child = resolve_colr_glyph_paint(glyph_id, depth, stack)

        PaintColrGlyph.new(format: format, offset: offset, glyph_id: glyph_id,
                           paint: child)
      end

      # PaintTransform (format 12) / PaintVarTransform (format 13)
      def parse_paint_transform(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintTransform")
        transform_offset = read_uint24(offset + 4, "PaintTransform")
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintTransform paint")
        transform = parse_affine_transform(offset, transform_offset,
                                           format == 13)

        PaintTransform.new(format: format, offset: offset, paint: child,
                           transform: transform)
      end

      # PaintTranslate (format 14) / PaintVarTranslate (format 15)
      def parse_paint_translate(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintTranslate")
        dx = read_int16(offset + 4, "PaintTranslate")
        dy = read_int16(offset + 6, "PaintTranslate")
        var_index_base = format == 15 ? read_uint32(offset + 8, "PaintVarTranslate") : nil
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintTranslate paint")

        PaintTranslate.new(format: format, offset: offset, paint: child,
                           dx: dx, dy: dy, var_index_base: var_index_base)
      end

      # PaintScale (format 16) / PaintVarScale (format 17)
      def parse_paint_scale(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintScale")
        scale_x_raw = read_int16(offset + 4, "PaintScale")
        scale_y_raw = read_int16(offset + 6, "PaintScale")
        var_index_base = format == 17 ? read_uint32(offset + 8, "PaintVarScale") : nil
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintScale paint")

        PaintScale.new(format: format, offset: offset, paint: child,
                       scale_x_raw: scale_x_raw, scale_y_raw: scale_y_raw,
                       var_index_base: var_index_base)
      end

      # PaintScaleAroundCenter (format 18) / var (format 19)
      def parse_paint_scale_around_center(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintScaleAroundCenter")
        scale_x_raw = read_int16(offset + 4, "PaintScaleAroundCenter")
        scale_y_raw = read_int16(offset + 6, "PaintScaleAroundCenter")
        center_x = read_int16(offset + 8, "PaintScaleAroundCenter")
        center_y = read_int16(offset + 10, "PaintScaleAroundCenter")
        var_index_base = format == 19 ? read_uint32(offset + 12, "PaintVarScaleAroundCenter") : nil
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintScaleAroundCenter paint")

        PaintScaleAroundCenter.new(format: format, offset: offset, paint: child,
                                   scale_x_raw: scale_x_raw,
                                   scale_y_raw: scale_y_raw,
                                   center_x: center_x, center_y: center_y,
                                   var_index_base: var_index_base)
      end

      # PaintScaleUniform (format 20) / PaintVarScaleUniform (format 21)
      def parse_paint_scale_uniform(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintScaleUniform")
        scale_raw = read_int16(offset + 4, "PaintScaleUniform")
        var_index_base = format == 21 ? read_uint32(offset + 6, "PaintVarScaleUniform") : nil
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintScaleUniform paint")

        PaintScaleUniform.new(format: format, offset: offset, paint: child,
                              scale_raw: scale_raw,
                              var_index_base: var_index_base)
      end

      # PaintScaleUniformAroundCenter (format 22) / var (format 23)
      def parse_paint_scale_uniform_around_center(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintScaleUniformAroundCenter")
        scale_raw = read_int16(offset + 4, "PaintScaleUniformAroundCenter")
        center_x = read_int16(offset + 6, "PaintScaleUniformAroundCenter")
        center_y = read_int16(offset + 8, "PaintScaleUniformAroundCenter")
        var_index_base = format == 23 ? read_uint32(offset + 10, "PaintVarScaleUniformAroundCenter") : nil
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintScaleUniformAroundCenter paint")

        PaintScaleUniformAroundCenter.new(format: format, offset: offset,
                                          paint: child, scale_raw: scale_raw,
                                          center_x: center_x,
                                          center_y: center_y,
                                          var_index_base: var_index_base)
      end

      # PaintRotate (format 24) / PaintVarRotate (format 25)
      def parse_paint_rotate(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintRotate")
        angle_raw = read_int16(offset + 4, "PaintRotate")
        var_index_base = format == 25 ? read_uint32(offset + 6, "PaintVarRotate") : nil
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintRotate paint")

        PaintRotate.new(format: format, offset: offset, paint: child,
                        angle_raw: angle_raw, var_index_base: var_index_base)
      end

      # PaintRotateAroundCenter (format 26) / var (format 27)
      def parse_paint_rotate_around_center(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintRotateAroundCenter")
        angle_raw = read_int16(offset + 4, "PaintRotateAroundCenter")
        center_x = read_int16(offset + 6, "PaintRotateAroundCenter")
        center_y = read_int16(offset + 8, "PaintRotateAroundCenter")
        var_index_base = format == 27 ? read_uint32(offset + 10, "PaintVarRotateAroundCenter") : nil
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintRotateAroundCenter paint")

        PaintRotateAroundCenter.new(format: format, offset: offset, paint: child,
                                    angle_raw: angle_raw, center_x: center_x,
                                    center_y: center_y,
                                    var_index_base: var_index_base)
      end

      # PaintSkew (format 28) / PaintVarSkew (format 29)
      def parse_paint_skew(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintSkew")
        x_skew_angle_raw = read_int16(offset + 4, "PaintSkew")
        y_skew_angle_raw = read_int16(offset + 6, "PaintSkew")
        var_index_base = format == 29 ? read_uint32(offset + 8, "PaintVarSkew") : nil
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintSkew paint")

        PaintSkew.new(format: format, offset: offset, paint: child,
                      x_skew_angle_raw: x_skew_angle_raw,
                      y_skew_angle_raw: y_skew_angle_raw,
                      var_index_base: var_index_base)
      end

      # PaintSkewAroundCenter (format 30) / var (format 31)
      def parse_paint_skew_around_center(offset, format, depth, stack)
        paint_offset = read_uint24(offset + 1, "PaintSkewAroundCenter")
        x_skew_angle_raw = read_int16(offset + 4, "PaintSkewAroundCenter")
        y_skew_angle_raw = read_int16(offset + 6, "PaintSkewAroundCenter")
        center_x = read_int16(offset + 8, "PaintSkewAroundCenter")
        center_y = read_int16(offset + 10, "PaintSkewAroundCenter")
        var_index_base = format == 31 ? read_uint32(offset + 12, "PaintVarSkewAroundCenter") : nil
        child = parse_relative_paint(offset, paint_offset, depth, stack,
                                     "PaintSkewAroundCenter paint")

        PaintSkewAroundCenter.new(format: format, offset: offset, paint: child,
                                  x_skew_angle_raw: x_skew_angle_raw,
                                  y_skew_angle_raw: y_skew_angle_raw,
                                  center_x: center_x, center_y: center_y,
                                  var_index_base: var_index_base)
      end

      # PaintComposite (format 32)
      def parse_paint_composite(offset, format, depth, stack)
        source_offset = read_uint24(offset + 1, "PaintComposite")
        composite_mode = read_uint8(offset + 4, "PaintComposite")
        backdrop_offset = read_uint24(offset + 5, "PaintComposite")
        unless COMPOSITE_MODE_NAMES.key?(composite_mode)
          raise CorruptedTableError,
                "Unsupported composite mode: #{composite_mode}"
        end

        source_paint = parse_relative_paint(offset, source_offset, depth, stack,
                                            "PaintComposite source")
        backdrop_paint = parse_relative_paint(offset, backdrop_offset, depth,
                                              stack, "PaintComposite backdrop")

        PaintComposite.new(format: format, offset: offset,
                           source_paint: source_paint,
                           composite_mode: composite_mode,
                           backdrop_paint: backdrop_paint)
      end

      # Resolve the child paint referenced by a relative Offset24
      def parse_relative_paint(offset, relative_offset, depth, stack, label)
        if relative_offset.zero?
          raise CorruptedTableError, "Invalid #{label} offset: 0"
        end

        parse_paint_at(offset + relative_offset, depth: depth + 1, stack: stack)
      end

      # Resolve a LayerList paint offset
      def resolve_layer_paint(index, depth, stack)
        relative_offset = layer_list_offsets[index]
        if relative_offset.zero?
          raise CorruptedTableError,
                "Invalid LayerList paint offset: 0 (index #{index})"
        end

        parse_paint_at(layer_list_offset + relative_offset,
                       depth: depth + 1, stack: stack)
      end

      # Resolve PaintColrGlyph's referenced base glyph paint
      def resolve_colr_glyph_paint(glyph_id, depth, stack)
        absolute = @base_glyph_paint_records_by_glyph[glyph_id]
        return nil unless absolute

        parse_paint_at(absolute, depth: depth + 1, stack: stack)
      end

      # Parse a gradient's ColorLine / VarColorLine subtable
      def parse_gradient_color_line(offset, format, label)
        color_line_offset = read_uint24(offset + 1, label)
        if color_line_offset.zero?
          raise CorruptedTableError, "Invalid #{label} ColorLine offset: 0"
        end

        parse_color_line(offset + color_line_offset, format.odd?)
      end

      # Parse a ColorLine or VarColorLine
      def parse_color_line(offset, variable)
        extend_mode = read_uint8(offset, "ColorLine")
        unless EXTEND_MODE_NAMES.key?(extend_mode)
          raise CorruptedTableError,
                "Unsupported ColorLine extend mode: #{extend_mode}"
        end

        num_stops = read_uint16(offset + 1, "ColorLine")
        stop_size = variable ? 10 : 6
        ensure_bytes!(offset + 3, num_stops * stop_size,
                      "ColorLine.colorStops")

        stops = Array.new(num_stops) do |i|
          stop_offset = offset + 3 + (i * stop_size)
          parse_color_stop(stop_offset, variable)
        end

        if variable
          VarColorLine.new(extend_mode: extend_mode, stops: stops)
        else
          ColorLine.new(extend_mode: extend_mode, stops: stops)
        end
      end

      # Parse one ColorStop or VarColorStop
      def parse_color_stop(offset, variable)
        stop_offset_raw = read_int16(offset, "ColorStop")
        palette_index = read_uint16(offset + 2, "ColorStop")
        alpha_raw = read_int16(offset + 4, "ColorStop")

        if variable
          VarColorStop.new(stop_offset_raw: stop_offset_raw,
                           palette_index: palette_index,
                           alpha_raw: alpha_raw,
                           var_index_base: read_uint32(offset + 6,
                                                       "VarColorStop"))
        else
          ColorStop.new(stop_offset_raw: stop_offset_raw,
                        palette_index: palette_index,
                        alpha_raw: alpha_raw)
        end
      end

      # Parse an Affine2x3 or VarAffine2x3 transform
      def parse_affine_transform(paint_offset, relative_offset, variable)
        if relative_offset.zero?
          raise CorruptedTableError, "Invalid PaintTransform transform offset: 0"
        end

        offset = paint_offset + relative_offset
        xx_raw = read_int32(offset, "Affine2x3")
        yx_raw = read_int32(offset + 4, "Affine2x3")
        xy_raw = read_int32(offset + 8, "Affine2x3")
        yy_raw = read_int32(offset + 12, "Affine2x3")
        dx_raw = read_int32(offset + 16, "Affine2x3")
        dy_raw = read_int32(offset + 20, "Affine2x3")

        if variable
          VarAffine2x3.new(xx_raw: xx_raw, yx_raw: yx_raw, xy_raw: xy_raw,
                           yy_raw: yy_raw, dx_raw: dx_raw, dy_raw: dy_raw,
                           var_index_base: read_uint32(offset + 24,
                                                       "VarAffine2x3"))
        else
          Affine2x3.new(xx_raw: xx_raw, yx_raw: yx_raw, xy_raw: xy_raw,
                        yy_raw: yy_raw, dx_raw: dx_raw, dy_raw: dy_raw)
        end
      end

      # Find base glyph record for a specific glyph ID (COLR v0)
      #
      # Uses binary search since base glyph records are sorted by glyph ID
      #
      # @param glyph_id [Integer] Glyph ID to find
      # @return [BaseGlyphRecord, nil] Base glyph record or nil if not found
      def find_base_glyph_record(glyph_id)
        left = 0
        right = base_glyph_records.length - 1

        while left <= right
          mid = (left + right) / 2
          record = base_glyph_records[mid]

          if record.glyph_id == glyph_id
            return record
          elsif record.glyph_id < glyph_id
            left = mid + 1
          else
            right = mid - 1
          end
        end

        nil
      end

      # Size of the raw COLR table data
      def data_size
        raw_data.bytesize
      end

      # Raise unless `length` bytes are available at `offset`
      def ensure_bytes!(offset, length, what)
        return if offset >= 0 && length >= 0 && offset + length <= data_size

        raise CorruptedTableError,
              "truncated COLR table: #{what} requires #{length} bytes " \
              "at offset #{offset} (table size #{data_size})"
      end

      def read_uint8(offset, what)
        ensure_bytes!(offset, 1, what)
        raw_data.getbyte(offset)
      end

      def read_uint16(offset, what)
        ensure_bytes!(offset, 2, what)
        raw_data.byteslice(offset, 2).unpack1("n")
      end

      def read_int16(offset, what)
        ensure_bytes!(offset, 2, what)
        raw_data.byteslice(offset, 2).unpack1("s>")
      end

      def read_uint24(offset, what)
        ensure_bytes!(offset, 3, what)
        bytes = raw_data.byteslice(offset, 3).bytes
        (bytes[0] << 16) | (bytes[1] << 8) | bytes[2]
      end

      def read_uint32(offset, what)
        ensure_bytes!(offset, 4, what)
        raw_data.byteslice(offset, 4).unpack1("N")
      end

      def read_int32(offset, what)
        ensure_bytes!(offset, 4, what)
        raw_data.byteslice(offset, 4).unpack1("l>")
      end
    end
  end
end
