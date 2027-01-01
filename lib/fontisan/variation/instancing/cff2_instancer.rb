# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Produces a static OpenType/CFF2 font from a CFF2 variable font:
      # evaluates blend/vsindex operators in CharStrings and Private DICTs at
      # the requested location, applies HVAR/MVAR deltas, resolves layout
      # variation data and drops all variation tables.
      class Cff2Instancer
        include InstanceNaming

        DROPPED = %w[fvar avar HVAR VVAR MVAR STAT cvar DSIG].freeze
        REQUIRED = %w[head hhea hmtx maxp CFF2].freeze
        PRIVATE_OPERATOR = 18

        # CFF2 Private DICT operators that survive into a static instance.
        CFF2_PRIVATE_KEYS = %i[
          blue_values other_blues family_blues family_other_blues
          blue_scale blue_shift blue_fuzz std_hw std_vw stem_snap_h
          stem_snap_v language_group expansion_factor
        ].freeze
        DELTA_KEYS = %i[
          blue_values other_blues family_blues family_other_blues
          stem_snap_h stem_snap_v
        ].freeze

        PRIVATE_CODES = Fontisan::Tables::Cff::Dict::OPERATORS
          .merge(Fontisan::Tables::Cff::PrivateDict::PRIVATE_DICT_OPERATORS)
          .each_with_object({}) { |(code, name), map| map[name] = code }
          .freeze

        # @param tables [Hash{String=>String}] raw tables of the variable font
        # @param coordinates [Hash{String=>Numeric}] axis tag => user value
        def initialize(tables, coordinates)
          @tables = tables
          @coordinates = coordinates
          check_font!
          @space = AxisSpace.new(tables["fvar"], tables["avar"])
          @location = @space.validate(coordinates)
          @norm = @space.normalize(@location)
        end

        # @return [Hash{String=>String}] raw tables of the static instance
        def call
          num_glyphs = @tables["maxp"][4, 2].unpack1("n")
          cff2 = Tables::Cff2.read(@tables["CFF2"])
          out = @tables.except(*DROPPED)
          out["CFF2"] = build_static_cff2(cff2, num_glyphs)
          read_metrics(num_glyphs)
          write_hmtx(out)
          MvarApplier.new(@tables["MVAR"]).apply(out, @norm) if @tables["MVAR"]
          update_head_hhea(out)
          LayoutInstancer.new(out, @norm).resolve!
          ColrInstancer.new(out, @norm).resolve!
          update_os2(out)
          update_name(out)
          out
        end

        private

        def check_font!
          unless @tables["fvar"]
            raise MissingVariationTableError.new(table: "fvar")
          end

          REQUIRED.each do |tag|
            next if @tables[tag]

            raise MissingTableError, "Font missing required #{tag} table"
          end
        end

        def build_static_cff2(cff2, num_glyphs)
          @glyph_bounds = []
          charstrings = Array.new(num_glyphs) do |gid|
            charstring = cff2.charstring_for_glyph(
              gid, coords: @norm, blend_round: true
            )
            path = charstring ? charstring.path : []
            @glyph_bounds << path_bounds(path)
            Cff2CharstringWriter.write(path)
          end
          charstrings_index = Tables::Cff2::IndexBuilder.build(charstrings)
          fd_count = [cff2.font_dicts.size, 1].max
          private_blobs = Array.new(fd_count) do |fd|
            priv = cff2.private_dict(fd, coords: @norm, round_blends: true)
            encode_private_dict(priv)
          end
          fd_select = build_fd_select(cff2, num_glyphs, fd_count)
          assemble_cff2(cff2, charstrings_index, private_blobs, fd_select)
        end

        def encode_private_dict(private_dict)
          return "".b unless private_dict

          out = +"".b
          private_dict.raw_hash.each do |name, value|
            next unless CFF2_PRIVATE_KEYS.include?(name)

            code = PRIVATE_CODES[name]
            next unless code

            operands = if DELTA_KEYS.include?(name)
                         delta_operands(Array(value))
                       elsif value.is_a?(Array)
                         value
                       else
                         [value]
                       end
            out << Tables::Cff2::DictEncoder.encode_entry(operands, code)
          end
          out
        end

        def delta_operands(values)
          previous = 0
          values.map do |value|
            current = value.is_a?(Float) ? (value + 0.5).floor : value
            delta = current - previous
            previous = current
            delta
          end
        end

        def build_fd_select(cff2, num_glyphs, fd_count)
          return nil if fd_count <= 1

          assignments = (cff2.fd_select || Array.new(num_glyphs, 0))
            .first(num_glyphs)
          assignments += [0] * (num_glyphs - assignments.size)
          Tables::Cff2::FdSelect.build(assignments)
        end

        def assemble_cff2(cff2, charstrings_index, private_blobs, fd_select)
          header_size = Tables::Cff2::Header::BYTESIZE
          global_subrs = [0].pack("N")
          fd_placeholders = private_blobs.map do |blob|
            encode_font_dict(blob, 0)
          end
          fd_array = Tables::Cff2::IndexBuilder.build(fd_placeholders)
          other_top = encode_other_top_dict(cff2.top_dict)

          top_dict_size = other_top.bytesize + offset_entry_size(17) +
            offset_entry_size([12, 36]) +
            (fd_select ? offset_entry_size([12, 37]) : 0)
          charstrings_pos = header_size + top_dict_size + global_subrs.bytesize
          fd_array_pos = charstrings_pos + charstrings_index.bytesize
          fd_select_pos = fd_array_pos + fd_array.bytesize
          privates_start = fd_select_pos + (fd_select ? fd_select.bytesize : 0)

          private_offsets = []
          pos = privates_start
          private_blobs.each do |blob|
            private_offsets << pos
            pos += blob.bytesize
          end
          fd_dicts = private_blobs.each_with_index.map do |blob, i|
            encode_font_dict(blob, private_offsets[i])
          end
          fd_array = Tables::Cff2::IndexBuilder.build(fd_dicts)

          top_dict = +"".b
          top_dict << other_top
          top_dict << offset_operand(charstrings_pos) << [17].pack("C")
          top_dict << offset_operand(fd_array_pos) << [12, 36].pack("C*")
          if fd_select
            top_dict << offset_operand(fd_select_pos) << [12, 37].pack("C*")
          end
          raise CorruptedTableError, "CFF2 Top DICT size mismatch" unless top_dict.bytesize == top_dict_size

          table = Tables::Cff2::Header.build(top_dict_size: top_dict.bytesize)
          table << top_dict << global_subrs << charstrings_index << fd_array
          table << fd_select if fd_select
          private_blobs.each { |blob| table << blob }
          table
        end

        def encode_font_dict(blob, offset)
          return "".b if blob.empty?

          Tables::Cff2::DictEncoder.encode_integer(blob.bytesize) +
            offset_operand(offset) + [PRIVATE_OPERATOR].pack("C")
        end

        def encode_other_top_dict(top_dict)
          out = +"".b
          top_dict.each do |code, value|
            next if [24, 17, [12, 36], [12, 37]].include?(code)

            operands = value.is_a?(Array) ? value : [value]
            out << Tables::Cff2::DictEncoder.encode_entry(operands, code)
          end
          out
        end

        # Fixed-width 5-byte DICT integer so Top DICT and Font DICT sizes do
        # not depend on the resolved offsets.
        def offset_operand(value)
          [29, value].pack("CN")
        end

        def offset_entry_size(code)
          offset_operand(0).bytesize + (code.is_a?(Array) ? code.size : 1)
        end

        def read_metrics(num_glyphs)
          nhm = @tables["hhea"][34, 2].unpack1("n")
          hmtx = @tables["hmtx"]
          @advances = []
          @lsbs = []
          num_glyphs.times do |gid|
            if gid < nhm
              @advances << hmtx[gid * 4, 2].unpack1("n")
              @lsbs << hmtx[(gid * 4) + 2, 2].unpack1("s>")
            else
              @advances << @advances.last
              @lsbs << hmtx[nhm * 4 + ((gid - nhm) * 2), 2].unpack1("s>")
            end
          end
          @hvar = @tables["HVAR"] ? ItemVariationStore.new(@tables["HVAR"]) : nil
        end

        def write_hmtx(out)
          hmtx = +"".b
          @advances.each_with_index do |advance, gid|
            updated = if @hvar
                        advance + round(@hvar.advance_delta(gid, @norm))
                      else
                        advance
                      end
            hmtx << [[updated, 0].max, @lsbs[gid]].pack("ns>")
          end
          out["hmtx"] = hmtx
          hhea = out["hhea"].dup
          hhea[34, 2] = [@advances.size].pack("n")
          out["hhea"] = hhea
        end

        def update_head_hhea(out)
          drawn = []
          @advances.each_with_index do |advance, gid|
            bounds = @glyph_bounds[gid]
            drawn << [advance, @lsbs[gid], bounds] if bounds
          end
          return if drawn.empty?

          head = out["head"].dup
          head[36, 8] = [
            drawn.map { |_, _, b| floor_bound(b[0]) }.min,
            drawn.map { |_, _, b| floor_bound(b[1]) }.min,
            drawn.map { |_, _, b| ceil_bound(b[2]) }.max,
            drawn.map { |_, _, b| ceil_bound(b[3]) }.max,
          ].pack("s>4")
          out["head"] = head
          hhea = out["hhea"].dup
          widths = drawn.map do |_, _, b|
            ceil_bound(b[2]) - floor_bound(b[0])
          end
          min_lsb = drawn.map { |_, lsb, _| lsb }.min
          min_rsb = drawn.each_with_index
            .map { |(advance, lsb, _), i| advance - lsb - widths[i] }.min
          max_ext = drawn.each_with_index
            .map { |(_, lsb, _), i| lsb + widths[i] }.max
          hhea[10, 8] = [@advances.max, min_lsb, min_rsb, max_ext].pack("ns>s>s>")
          out["hhea"] = hhea
        end

        def path_bounds(path)
          min_x = min_y = Float::INFINITY
          max_x = max_y = -Float::INFINITY
          cx = cy = 0.0
          path.each do |command|
            case command[:type]
            when :move_to
              x = command[:x].to_f
              y = command[:y].to_f
              min_x = [min_x, x].min
              max_x = [max_x, x].max
              min_y = [min_y, y].min
              max_y = [max_y, y].max
              cx = x
              cy = y
            when :line_to
              x = command[:x].to_f
              y = command[:y].to_f
              min_x = [min_x, x].min
              max_x = [max_x, x].max
              min_y = [min_y, y].min
              max_y = [max_y, y].max
              cx = x
              cy = y
            when :curve_to
              x1 = command[:x1].to_f
              y1 = command[:y1].to_f
              x2 = command[:x2].to_f
              y2 = command[:y2].to_f
              x = command[:x].to_f
              y = command[:y].to_f
              xs = cubic_distribution(cx, x1, x2, x)
              ys = cubic_distribution(cy, y1, y2, y)
              min_x = [min_x, xs[0]].min
              max_x = [max_x, xs[1]].max
              min_y = [min_y, ys[0]].min
              max_y = [max_y, ys[1]].max
              cx = x
              cy = y
            end
          end
          return nil if min_x == Float::INFINITY

          [min_x, min_y, max_x, max_y]
        end

        def floor_bound(value)
          value.round(6).floor
        end

        def ceil_bound(value)
          value.round(6).ceil
        end

        # [min, max] of one cubic Bezier axis over t in [0, 1].
        def cubic_distribution(start, ctrl1, ctrl2, finish)
          values = [start, finish]
          a = -start + (3 * ctrl1) - (3 * ctrl2) + finish
          b = (2 * start) - (4 * ctrl1) + (2 * ctrl2)
          c = -start + ctrl1
          roots = quadratic_roots(a, b, c)
          roots.each do |t|
            next unless t.positive? && t < 1

            u = 1.0 - t
            values << ((u * u * u * start) + (3 * u * u * t * ctrl1) +
                       (3 * u * t * t * ctrl2) + (t * t * t * finish))
          end
          values.minmax
        end

        def quadratic_roots(a, b, c)
          if a.abs < 1e-12
            return b.abs < 1e-12 ? [] : [-c / b]
          end

          discriminant = (b * b) - (4 * a * c)
          return [] if discriminant.negative?

          root = Math.sqrt(discriminant)
          [(-b + root) / (2 * a), (-b - root) / (2 * a)]
        end
      end
    end
  end
end
