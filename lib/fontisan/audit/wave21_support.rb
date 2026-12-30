# frozen_string_literal: true

module Fontisan
  module Audit
    # Shared binary readers and table decoders for Fontspector parity wave 21:
    # suspicious_sidebearings, tabular_kerning, hinting_impact,
    # freetype_rasterizer, interpolation_issues and
    # varfont/duplexed_axis_reflow.
    #
    # The helpers intentionally read raw table bytes (like the Rust tier's
    # module) so both engines run the same algorithm and produce identical
    # messages; the typed table models are used only where both tiers already
    # agree on their semantics.
    module Wave21Support
      # Codepoint ranges for the Unicode categories tabular_kerning treats as
      # symbols: Nd, No, Nl, Sm and Sc (inclusive, merged and sorted).
      SYMBOL_RANGES_HEX = "24-24 2b-2b 30-39 3c-3e 7c-7c 7e-7e a2-a5 ac-ac " \
                          "b1-b3 b9-b9 bc-be d7-d7 f7-f7 3f6-3f6 58f-58f " \
                          "606-608 60b-60b 660-669 6f0-6f9 7c0-7c9 7fe-7ff " \
                          "966-96f 9e6-9ef 9f2-9f9 9fb-9fb a66-a6f ae6-aef " \
                          "af1-af1 b66-b6f b72-b77 be6-bf2 bf9-bf9 c66-c6f " \
                          "c78-c7e ce6-cef d58-d5e d66-d78 de6-def e3f-e3f " \
                          "e50-e59 ed0-ed9 f20-f33 1040-1049 1090-1099 " \
                          "1369-137c 16ee-16f0 17db-17db 17e0-17e9 17f0-17f9 " \
                          "1810-1819 1946-194f 19d0-19da 1a80-1a89 1a90-1a99 " \
                          "1b50-1b59 1bb0-1bb9 1c40-1c49 1c50-1c59 2044-2044 " \
                          "2052-2052 2070-2070 2074-207c 2080-208c 20a0-20bf " \
                          "2118-2118 2140-2144 214b-214b 2150-2182 2185-2189 " \
                          "2190-2194 219a-219b 21a0-21a0 21a3-21a3 21a6-21a6 " \
                          "21ae-21ae 21ce-21cf 21d2-21d2 21d4-21d4 21f4-22ff " \
                          "2320-2321 237c-237c 239b-23b3 23dc-23e1 2460-249b " \
                          "24ea-24ff 25b7-25b7 25c1-25c1 25f8-25ff 266f-266f " \
                          "2776-2793 27c0-27c4 27c7-27e5 27f0-27ff 2900-2982 " \
                          "2999-29d7 29dc-29fb 29fe-2aff 2b30-2b44 2b47-2b4c " \
                          "2cfd-2cfd 3007-3007 3021-3029 3038-303a 3192-3195 " \
                          "3220-3229 3248-324f 3251-325f 3280-3289 32b1-32bf " \
                          "a620-a629 a6e6-a6ef a830-a835 a838-a838 a8d0-a8d9 " \
                          "a900-a909 a9d0-a9d9 a9f0-a9f9 aa50-aa59 abf0-abf9 " \
                          "fb29-fb29 fdfc-fdfc fe62-fe62 fe64-fe66 fe69-fe69 " \
                          "ff04-ff04 ff0b-ff0b ff10-ff19 ff1c-ff1e ff5c-ff5c " \
                          "ff5e-ff5e ffe0-ffe2 ffe5-ffe6 ffe9-ffec 10107-10133 " \
                          "10140-10178 1018a-1018b 102e1-102fb 10320-10323 " \
                          "10341-10341 1034a-1034a 103d1-103d5 104a0-104a9 " \
                          "10858-1085f 10879-1087f 108a7-108af 108fb-108ff " \
                          "10916-1091b 109bc-109bd 109c0-109cf 109d2-109ff " \
                          "10a40-10a48 10a7d-10a7e 10a9d-10a9f 10aeb-10aef " \
                          "10b58-10b5f 10b78-10b7f 10ba9-10baf 10cfa-10cff " \
                          "10d30-10d39 10e60-10e7e 10f1d-10f26 10f51-10f54 " \
                          "10fc5-10fcb 11052-1106f 110f0-110f9 11136-1113f " \
                          "111d0-111d9 111e1-111f4 112f0-112f9 11450-11459 " \
                          "114d0-114d9 11650-11659 116c0-116c9 11730-1173b " \
                          "118e0-118f2 11950-11959 11c50-11c6c 11d50-11d59 " \
                          "11da0-11da9 11fc0-11fd4 11fdd-11fe0 12400-1246e " \
                          "16a60-16a69 16b50-16b59 16b5b-16b61 16e80-16e96 " \
                          "1d2e0-1d2f3 1d360-1d378 1d6c1-1d6c1 1d6db-1d6db " \
                          "1d6fb-1d6fb 1d715-1d715 1d735-1d735 1d74f-1d74f " \
                          "1d76f-1d76f 1d789-1d789 1d7a9-1d7a9 1d7c3-1d7c3 " \
                          "1d7ce-1d7ff 1e140-1e149 1e2f0-1e2f9 1e2ff-1e2ff " \
                          "1e8c7-1e8cf 1e950-1e959 1ec71-1ecab 1ecad-1ecb4 " \
                          "1ed01-1ed2d 1ed2f-1ed3d 1eef0-1eef1 1f100-1f10c " \
                          "1fbf0-1fbf9"

      SYMBOL_RANGES = SYMBOL_RANGES_HEX.split.map do |pair|
        low, high = pair.split("-")
        [low.to_i(16), high.to_i(16)]
      end.freeze

      Axis = Struct.new(:tag, :min_value, :default_value, :max_value, keyword_init: true)
      Fvar = Struct.new(:axes, :instances, keyword_init: true)
      Avar = Struct.new(:major, :segments, :v2_store, keyword_init: true)
      RegionAxis = Struct.new(:start, :peak, :finish, keyword_init: true)
      VarData = Struct.new(:item_count, :word_count, :long_words,
                           :region_indices, :rows, :row_size, keyword_init: true)
      VarStore = Struct.new(:regions, :datas, keyword_init: true)

      module_function

      # ---- binary readers -------------------------------------------------

      def bytes(data, off, len)
        return nil if data.nil? || off.negative? || len.negative?

        out = data.byteslice(off, len)
        out && out.bytesize == len ? out : nil
      end

      def u8(data, off)
        return nil if data.nil? || off.negative? || off + 1 > data.bytesize

        data.getbyte(off)
      end

      def u16(data, off)
        b = bytes(data, off, 2)
        b&.unpack1("n")
      end

      def i16(data, off)
        b = bytes(data, off, 2)
        b&.unpack1("s>")
      end

      def u32(data, off)
        b = bytes(data, off, 4)
        b&.unpack1("N")
      end

      def i32(data, off)
        b = bytes(data, off, 4)
        b&.unpack1("l>")
      end

      def f2dot14(data, off)
        v = i16(data, off)
        v && v / 16384.0
      end

      def popcount(value)
        count = 0
        x = value
        while x.positive?
          count += x & 1
          x >>= 1
        end
        count
      end

      def tag_string(raw)
        return "" unless raw

        raw.bytes.map do |byte|
          (0x20..0x7E).cover?(byte) ? byte.chr : format("{0x%02X}", byte)
        end.join
      end

      def table_data(font, tag)
        return nil unless font.has_table?(tag)

        font.table_data(tag)
      rescue StandardError
        nil
      end

      def symbol_codepoint?(cp)
        SYMBOL_RANGES.any? { |low, high| cp >= low && cp <= high }
      end

      # ---- formatting (mirrors the Rust helpers) -------------------------

      # Ruby `Float#to_s` for integral values drops the `.0`; both engines use
      # this for f2dot14 axis values.
      def format_number(value)
        value == value.to_i ? value.to_i.to_s : value.to_s
      end

      # Round half away from zero to two decimals, matching Rust's `.round()`.
      def format_2(value)
        fixed = format_fixed(value, 100)
        "#{fixed[0]}#{fixed[1]}.#{fixed[2].to_s.rjust(2, '0')}"
      end

      def format_1(value)
        fixed = format_fixed(value, 10)
        "#{fixed[0]}#{fixed[1]}.#{fixed[2]}"
      end

      # Returns [sign, integer_part, fractional_part] for round(value*scale).
      def format_fixed(value, scale)
        scaled = (value * scale).round
        sign = scaled.negative? ? "-" : ""
        magnitude = scaled.abs
        [sign, (magnitude / scale).to_s, magnitude % scale]
      end

      # Rust `{:?}` for a str.
      def debug_str(text)
        out = +'"'
        text.each_char do |ch|
          out << case ch
                 when '"' then '\\"'
                 when "\\" then "\\\\"
                 when "\n" then "\\n"
                 when "\r" then "\\r"
                 when "\t" then "\\t"
                 when "\0" then "\\0"
                 else
                   cp = ch.ord
                   cp < 0x20 || cp == 0x7F ? format("\\u{%x}", cp) : ch
                 end
        end
        out << '"'
      end

      # ---- fvar / avar ----------------------------------------------------

      def parse_fvar(data)
        return nil if data.nil? || data.bytesize < 16

        axes_offset = u16(data, 4)
        axis_count = u16(data, 8)
        axis_size = u16(data, 10)
        instance_count = u16(data, 12)
        instance_size = u16(data, 14)
        return nil unless axes_offset && axis_count && axis_size &&
          instance_count && instance_size
        return nil if axis_size < 16

        axes = []
        axis_count.times do |i|
          base = axes_offset + (i * axis_size)
          raw_tag = bytes(data, base, 4)
          min = i32(data, base + 4)
          default = i32(data, base + 8)
          max = i32(data, base + 12)
          return nil unless raw_tag && min && default && max

          axes << Axis.new(tag: tag_string(raw_tag), min_value: min / 65_536.0,
                           default_value: default / 65_536.0,
                           max_value: max / 65_536.0)
        end

        instances = []
        inst_base = axes_offset + (axis_count * axis_size)
        instance_count.times do |i|
          base = inst_base + (i * instance_size)
          next if base + 4 > data.bytesize

          coords = []
          axis_count.times do |a|
            value = i32(data, base + 4 + (a * 4))
            break unless value

            coords << (value / 65_536.0)
          end
          instances << coords if coords.length == axis_count
        end
        Fvar.new(axes: axes, instances: instances)
      end

      def parse_avar(data)
        return nil if data.nil? || data.bytesize < 8

        major = u16(data, 0)
        axis_count = u16(data, 6)
        return nil unless major && axis_count

        if major >= 2
          store_offset = u32(data, 8)
          return Avar.new(major: major, segments: [], v2_store: store_offset&.positive?)
        end

        pos = 8
        segments = []
        axis_count.times do
          count = u16(data, pos)
          return nil unless count

          pos += 2
          pairs = []
          count.times do
            from = i16(data, pos)
            to = i16(data, pos + 2)
            return nil unless from && to

            pairs << [from / 16_384.0, to / 16_384.0]
            pos += 4
          end
          segments << pairs
        end
        Avar.new(major: major, segments: segments, v2_store: false)
      end

      def apply_avar(segments, value)
        return value if segments.nil? || segments.empty?
        return value - segments[0][0] + segments[0][1] if segments.length == 1

        first = segments[0]
        last = segments[-1]
        return value - first[0] + first[1] if value <= first[0]
        return value - last[0] + last[1] if value >= last[0]

        index = 0
        index += 1 while index + 1 < segments.length &&
            segments[index + 1][0] < value
        x0, y0 = segments[index]
        x1, y1 = segments[index + 1]
        return y0 if value == x0 || x1 == x0
        return y1 if value == x1

        y0 + (((value - x0) * (y1 - y0)) / (x1 - x0))
      end

      def inverse_avar(segments, value)
        return value if segments.nil? || segments.empty?
        return value - segments[0][1] + segments[0][0] if segments.length == 1

        first = segments[0]
        last = segments[-1]
        return value - first[1] + first[0] if value <= first[1]
        return value - last[1] + last[0] if value >= last[1]

        index = 0
        index += 1 while index + 1 < segments.length &&
            segments[index + 1][1] < value
        x0 = segments[index][1]
        y0 = segments[index][0]
        x1 = segments[index + 1][1]
        y1 = segments[index + 1][0]
        return y0 if value == x0 || x1 == x0
        return y1 if value == x1

        y0 + (((value - x0) * (y1 - y0)) / (x1 - x0))
      end

      def normalize_user(axes, avar, coords)
        axes.each_with_index.map do |axis, index|
          value = coords[index] || 0.0
          normalized = if value < axis.default_value
                         axis.default_value > axis.min_value ? (value - axis.default_value) / (axis.default_value - axis.min_value) : 0.0
                       elsif value > axis.default_value
                         axis.max_value > axis.default_value ? (value - axis.default_value) / (axis.max_value - axis.default_value) : 0.0
                       else
                         0.0
                       end
          normalized = -1.0 if normalized < -1.0
          normalized = 1.0 if normalized > 1.0
          if avar && avar.major == 1 && avar.segments[index]
            apply_avar(avar.segments[index], normalized)
          else
            normalized
          end
        end
      end

      def denormalize(axes, avar, norm)
        axes.each_with_index.map do |axis, index|
          value = norm[index] || 0.0
          if avar && avar.major == 1 && avar.segments[index]
            value = inverse_avar(avar.segments[index], value)
          end
          if value.negative?
            axis.default_value + (value * (axis.default_value - axis.min_value))
          elsif value.positive?
            axis.default_value + (value * (axis.max_value - axis.default_value))
          else
            axis.default_value
          end
        end
      end

      # ---- ItemVariationStore / HVAR --------------------------------------

      def parse_var_store(data, offset)
        return nil if data.nil? || offset.nil? || offset.negative?

        format_version = u16(data, offset)
        return nil unless format_version == 1

        region_list_offset = u32(data, offset + 2)
        data_count = u16(data, offset + 6)
        return nil unless region_list_offset && data_count

        data_offsets = Array.new(data_count) do |i|
          u32(data, offset + 8 + (i * 4))
        end
        return nil if data_offsets.any?(&:nil?)

        region_abs = offset + region_list_offset
        axis_count = u16(data, region_abs)
        region_count = u16(data, region_abs + 2)
        return nil unless axis_count && region_count

        regions = Array.new(region_count) do |r|
          base = region_abs + 4 + (r * axis_count * 6)
          Array.new(axis_count) do |a|
            start = i16(data, base + (a * 6))
            peak = i16(data, base + (a * 6) + 2)
            finish = i16(data, base + (a * 6) + 4)
            return nil unless start && peak && finish

            RegionAxis.new(start: start / 16_384.0, peak: peak / 16_384.0,
                           finish: finish / 16_384.0)
          end
        end

        datas = data_offsets.map do |relative|
          abs = offset + relative
          item_count = u16(data, abs)
          word_field = u16(data, abs + 2)
          region_index_count = u16(data, abs + 4)
          return nil unless item_count && word_field && region_index_count

          index_bytes = bytes(data, abs + 6, region_index_count * 2)
          return nil unless index_bytes

          long_words = (word_field & 0x8000) != 0
          word_count = word_field & 0x7FFF
          return nil if word_count > region_index_count

          big = long_words ? 4 : 2
          small = long_words ? 2 : 1
          row_size = (word_count * big) +
            ((region_index_count - word_count) * small)
          rows = bytes(data, abs + 6 + (region_index_count * 2),
                       item_count * row_size)
          return nil unless rows

          VarData.new(item_count: item_count, word_count: word_count,
                      long_words: long_words,
                      region_indices: index_bytes.unpack("n*"),
                      rows: rows, row_size: row_size)
        end
        VarStore.new(regions: regions, datas: datas)
      end

      def region_scalar(region, coords)
        scalar = 1.0
        region.each_with_index do |axis, index|
          peak = axis.peak
          lower = axis.start
          upper = axis.finish
          next if peak.zero? || lower > peak || peak > upper
          next if lower.negative? && upper.positive?

          value = coords[index] || 0.0
          next if value == peak
          return 0.0 if value <= lower || upper <= value

          scalar *= if value < peak
                      (value - lower) / (peak - lower)
                    else
                      (upper - value) / (upper - peak)
                    end
        end
        scalar
      end

      # The explicit delta row for +outer+/+inner+, or nil when out of range.
      def var_data_row_values(store, outer, inner)
        return nil if store.nil? || outer.negative? || inner.negative?

        data = store.datas[outer]
        return nil unless data
        return nil if inner >= data.item_count

        row = data.rows.byteslice(inner * data.row_size, data.row_size)
        return nil unless row

        count = data.region_indices.length
        words = [data.word_count, count].min
        values = []
        pos = 0
        if data.long_words
          words.times do
            value = i32(row, pos)
            return nil unless value

            values << value
            pos += 4
          end
          (count - words).times do |k|
            bytes_pair = row.byteslice(pos + (k * 2), 2)
            return nil unless bytes_pair && bytes_pair.bytesize == 2

            values << bytes_pair.unpack1("s>")
          end
        else
          words.times do
            value = i16(row, pos)
            return nil unless value

            values << value
            pos += 2
          end
          (count - words).times do |k|
            byte = row.getbyte(pos + k)
            return nil unless byte

            values << (byte >= 128 ? byte - 256 : byte)
          end
        end
        values
      end

      def store_delta(store, outer, inner, coords)
        return 0.0 if store.nil? || coords.empty?

        values = var_data_row_values(store, outer, inner)
        return 0.0 unless values

        data = store.datas[outer]
        total = 0.0
        values.each_with_index do |value, index|
          region = store.regions[data.region_indices[index]]
          next unless region

          total += value * region_scalar(region, coords)
        end
        total
      end

      # DeltaSetIndexMap lookup (`DeltaSetIndexMap::get`).
      def delta_index(data, map_offset, gid)
        return [0, gid] if map_offset.nil? || map_offset.zero?

        format_version = u8(data, map_offset)
        case format_version
        when 0
          count = u16(data, map_offset + 2)
          pos = map_offset + 4
        when 1
          count = u32(data, map_offset + 2)
          pos = map_offset + 6
        else
          return nil
        end
        return nil unless count

        if count.zero?
          return [(gid >> 16) & 0xFFFF, gid & 0xFFFF]
        end

        entry_format = u8(data, map_offset + 1)
        return nil unless entry_format

        bit_count = (entry_format & 0x0F) + 1
        size = ((entry_format & 0x30) >> 4) + 1
        return nil if size > 4

        entry_index = [gid, count - 1].min
        raw = bytes(data, pos + (entry_index * size), size)
        return nil unless raw

        entry = raw.bytes.inject(0) { |acc, byte| (acc << 8) | byte }
        [entry >> bit_count, entry & ((1 << bit_count) - 1)]
      end

      # Parsed HVAR table: item variation store plus the advance and LSB
      # delta-set index maps (offset zero means absent).
      class Hvar
        attr_reader :store, :advance_map_offset, :lsb_map_offset

        def initialize(data)
          @data = data
          store_offset = Wave21Support.u32(data, 4)
          @store = Wave21Support.parse_var_store(data, store_offset)
          raise ArgumentError, "invalid HVAR" unless @store

          @advance_map_offset = Wave21Support.u32(data, 8) || 0
          @lsb_map_offset = Wave21Support.u32(data, 12) || 0
        end

        def advance_delta(gid, coords)
          return 0.0 if coords.empty?

          index = Wave21Support.delta_index(@data, @advance_map_offset, gid)
          index ||= [0, gid]
          Wave21Support.store_delta(@store, index[0], index[1], coords)
        end

        def lsb_delta(gid, coords)
          return 0.0 if coords.empty? || @lsb_map_offset.zero?

          index = Wave21Support.delta_index(@data, @lsb_map_offset, gid)
          return 0.0 unless index

          Wave21Support.store_delta(@store, index[0], index[1], coords)
        end

        def region_peaks
          @store.regions.map { |region| region.map(&:peak) }
        end

        # Skrifa rounds the 48.16 accumulator to a whole design unit with
        # `F48Dot16::to_i32` (add 0x8000, then arithmetic shift).
        def advance_delta_int(gid, coords)
          (advance_delta(gid, coords) + 0.5).floor
        end

        def lsb_delta_int(gid, coords)
          (lsb_delta(gid, coords) + 0.5).floor
        end
      end

      def parse_hvar(data)
        return nil if data.nil? || data.bytesize < 20

        Hvar.new(data)
      rescue StandardError
        nil
      end

      # ---- glyf / loca / hmtx ---------------------------------------------

      # [advance_width, lsb] per glyph from raw maxp/hhea/hmtx, or nil.
      def hmtx_metrics(font)
        maxp = table_data(font, "maxp")
        hhea = table_data(font, "hhea")
        hmtx = table_data(font, "hmtx")
        return nil unless maxp && hhea && hmtx

        num_glyphs = u16(maxp, 4)
        number_of_h_metrics = u16(hhea, 34)
        return nil unless num_glyphs && number_of_h_metrics
        return nil if number_of_h_metrics < 1 || number_of_h_metrics > num_glyphs

        last_advance = u16(hmtx, (number_of_h_metrics - 1) * 4)
        return nil unless last_advance

        Array.new(num_glyphs) do |gid|
          if gid < number_of_h_metrics
            advance = u16(hmtx, gid * 4)
            lsb = i16(hmtx, gid * 4 + 2)
          else
            advance = last_advance
            lsb = i16(hmtx, number_of_h_metrics * 4 + (gid - number_of_h_metrics) * 2)
          end
          return nil unless advance && lsb

          [advance, lsb]
        end
      end

      # Parsed loca offsets for numGlyphs + 1 entries, or nil.
      def loca_offsets(font)
        maxp = table_data(font, "maxp")
        head = table_data(font, "head")
        loca = table_data(font, "loca")
        return nil unless maxp && head && loca

        num_glyphs = u16(maxp, 4)
        loc_format = i16(head, 50)
        return nil unless num_glyphs && loc_format

        long = loc_format != 0
        size = long ? 4 : 2
        return nil if loca.bytesize < (num_glyphs + 1) * size

        Array.new(num_glyphs + 1) do |i|
          if long
            u32(loca, i * 4)
          else
            v = u16(loca, i * 2)
            v && v * 2
          end
        end
      end

      # The glyf bytes for each glyph (nil for missing/out-of-bounds/empty).
      def glyf_slices(font)
        glyf = table_data(font, "glyf")
        offsets = loca_offsets(font)
        return nil unless glyf && offsets

        Array.new(offsets.length - 1) do |gid|
          start = offsets[gid]
          finish = offsets[gid + 1]
          next nil unless start && finish && finish > start
          next nil if finish > glyf.bytesize

          glyf.byteslice(start, finish - start)
        end
      end

      # Parsed outline metadata for hinting and gvar point accounting.
      # Returns { simple:, instructions:, point_count: } or nil.
      def outline_info(slice)
        return nil if slice.nil? || slice.empty?

        outline = Fontisan::Variation::Instancing::GlyphOutline.parse(slice)
        simple = !outline.composite?
        point_count = if simple
                        outline.end_pts.empty? ? 0 : outline.end_pts.last + 1
                      else
                        outline.components.length
                      end
        {
          simple: simple,
          instructions: outline.instructions.to_s.bytesize,
          point_count: point_count,
        }
      rescue StandardError
        nil
      end

      # ---- OpenType layout (GSUB / GPOS) ----------------------------------

      def feature_records(data)
        return [] if data.nil? || data.bytesize < 10

        fl_off = u16(data, 6)
        return [] if fl_off.nil? || fl_off.zero?

        count = u16(data, fl_off)
        return [] unless count

        raw = bytes(data, fl_off + 2, count * 6)
        return [] unless raw

        Array.new(count) do |i|
          base = i * 6
          [raw.byteslice(base, 4), raw.byteslice(base + 4, 2).unpack1("n")]
        end
      end

      def has_feature?(data, tag)
        feature_records(data).any? { |record_tag, _offset| record_tag == tag }
      end

      def feature_lookup_indices(data, feature_offset)
        fl_off = u16(data, 6)
        return [] unless fl_off

        abs = fl_off + feature_offset
        count = u16(data, abs + 2)
        return [] unless count

        raw = bytes(data, abs + 4, count * 2)
        return [] unless raw

        raw.unpack("n*")
      end

      # Whether GSUB has a tnum feature and its flattened lookup indices.
      def gsub_tnum(data)
        records = feature_records(data)
        tnum = records.select { |tag, _offset| tag == "tnum" }
        lookups = []
        tnum.each do |record|
          lookups.concat(feature_lookup_indices(data, record[1]))
        end
        { present: !tnum.empty?, lookups: lookups }
      end

      def lookup_offsets(data, lookup_list_offset)
        return nil if lookup_list_offset.nil? || lookup_list_offset.zero?

        count = u16(data, lookup_list_offset)
        return nil unless count

        raw = bytes(data, lookup_list_offset + 2, count * 2)
        return nil unless raw

        raw.unpack("n*")
      end

      Lookup = Struct.new(:abs, :type, :flag, :offsets, keyword_init: true)

      def parse_lookup(data, list_abs, lookup_offset)
        abs = list_abs + lookup_offset
        type = u16(data, abs)
        flag = u16(data, abs + 2)
        count = u16(data, abs + 4)
        return nil unless type && flag && count

        raw = bytes(data, abs + 6, count * 2)
        return nil unless raw

        Lookup.new(abs: abs, type: type, flag: flag,
                   offsets: raw.unpack("n*"))
      end

      # Effective [type, subtable_absolute_offset] pairs, resolving GSUB type 7
      # / GPOS type 9 extension subtables.
      def subtable_targets(data, lookup, extension_type)
        lookup.offsets.filter_map do |offset|
          sub_abs = lookup.abs + offset
          actual_type = lookup.type
          target_abs = sub_abs
          if lookup.type == extension_type
            format_version = u16(data, sub_abs)
            ext_type = u16(data, sub_abs + 2)
            ext_offset = u32(data, sub_abs + 4)
            next unless format_version == 1 && ext_type && ext_offset

            actual_type = ext_type
            target_abs = sub_abs + ext_offset
          end
          [actual_type, target_abs]
        end
      end

      def coverage_glyphs(data, abs)
        format_version = u16(data, abs)
        count = u16(data, abs + 2)
        return [] unless count

        case format_version
        when 1
          raw = bytes(data, abs + 4, count * 2)
          raw ? raw.unpack("n*") : []
        when 2
          raw = bytes(data, abs + 4, count * 6)
          return [] unless raw

          glyphs = []
          count.times do |i|
            start_gid = raw.byteslice(i * 6, 2).unpack1("n")
            end_gid = raw.byteslice(i * 6 + 2, 2).unpack1("n")
            next if start_gid > end_gid

            (start_gid..end_gid).each { |gid| glyphs << gid }
          end
          glyphs
        else
          []
        end
      end

      def class_def_map(data, abs)
        format_version = u16(data, abs)
        map = {}
        if format_version == 1
          start_gid = u16(data, abs + 2)
          count = u16(data, abs + 4)
          return map unless start_gid && count

          raw = bytes(data, abs + 6, count * 2)
          return map unless raw

          count.times do |i|
            cls = raw.byteslice(i * 2, 2).unpack1("n")
            map[start_gid + i] = cls unless cls.zero?
          end
        elsif format_version == 2
          count = u16(data, abs + 2)
          return map unless count

          raw = bytes(data, abs + 4, count * 6)
          return map unless raw

          count.times do |i|
            start_gid = raw.byteslice(i * 6, 2).unpack1("n")
            end_gid = raw.byteslice(i * 6 + 2, 2).unpack1("n")
            cls = raw.byteslice(i * 6 + 4, 2).unpack1("n")
            next if cls.zero? || start_gid > end_gid

            (start_gid..end_gid).each { |gid| map[gid] = cls }
          end
        end
        map
      end

      def value_record_size(format)
        popcount(format & 0xFF) * 2
      end

      # Byte offset of xAdvance inside a ValueRecord, or nil when absent.
      def x_advance_offset(format)
        return nil if (format & 0x0004).zero?

        offset = 0
        offset += 2 if (format & 0x0001) != 0
        offset += 2 if (format & 0x0002) != 0
        offset
      end

      # Byte offset of the xAdvance device offset inside a ValueRecord.
      def x_adv_device_offset(format)
        return nil if (format & 0x0040).zero?

        offset = 0
        [0x0001, 0x0002, 0x0004, 0x0008, 0x0010, 0x0020].each do |bit|
          offset += 2 if (format & bit) != 0
        end
        offset
      end

      # All PairPos subtables in the GPOS lookup list as kernel hashes, split
      # by format:
      #   { format: 1, pairs: [[left, right], ...] }
      #   { format: 2, class1: {gid=>class}, class2: {gid=>class},
      #     matrix: {[class1, class2] => true}, ... }
      def gpos_kernels(data)
        return [] if data.nil? || data.bytesize < 10

        lookup_list_offset = u16(data, 8)
        offsets = lookup_offsets(data, lookup_list_offset)
        return [] unless offsets

        kernels = []
        offsets.each do |lookup_offset|
          lookup = parse_lookup(data, lookup_list_offset, lookup_offset)
          next unless lookup

          subtable_targets(data, lookup, 9).each do |type, abs|
            next unless type == 2

            kernel = pair_pos_kernel(data, abs)
            kernels << kernel if kernel
          end
        end
        kernels
      end

      def pair_pos_kernel(data, sub_abs)
        format_version = u16(data, sub_abs)
        case format_version
        when 1
          pair_pos_kernel_1(data, sub_abs)
        when 2
          pair_pos_kernel_2(data, sub_abs)
        end
      end

      def pair_pos_kernel_1(data, sub_abs)
        cov_off = u16(data, sub_abs + 2)
        vf1 = u16(data, sub_abs + 4)
        vf2 = u16(data, sub_abs + 6)
        ps_count = u16(data, sub_abs + 8)
        return nil unless cov_off && vf1 && vf2 && ps_count

        offsets_raw = bytes(data, sub_abs + 10, ps_count * 2)
        return nil unless offsets_raw

        cov_glyphs = coverage_glyphs(data, sub_abs + cov_off)
        ps_offsets = offsets_raw.unpack("n*")
        size1 = value_record_size(vf1)
        size2 = value_record_size(vf2)
        xoff = x_advance_offset(vf1)
        doff = x_adv_device_offset(vf1)
        record_size = 2 + size1 + size2
        pairs = []
        devices = []
        [cov_glyphs.length, ps_offsets.length].min.times do |i|
          ps_abs = sub_abs + ps_offsets[i]
          rec_count = u16(data, ps_abs)
          next unless rec_count

          raw = bytes(data, ps_abs + 2, rec_count * record_size)
          next unless raw

          left = cov_glyphs[i]
          rec_count.times do |j|
            base = j * record_size
            second = raw.byteslice(base, 2).unpack1("n")
            if xoff
              value = raw.byteslice(base + 2 + xoff, 2)&.unpack1("s>")
              pairs << [left, second] if value && value != 0
            end
            next unless doff

            device = raw.byteslice(base + 2 + doff, 2)&.unpack1("n")
            devices << [left, second, ps_abs + device] if device && device != 0
          end
        end
        { format: 1, pairs: pairs, devices: devices }
      end

      def pair_pos_kernel_2(data, sub_abs)
        cov_off = u16(data, sub_abs + 2)
        vf1 = u16(data, sub_abs + 4)
        vf2 = u16(data, sub_abs + 6)
        cd1_off = u16(data, sub_abs + 8)
        cd2_off = u16(data, sub_abs + 10)
        c1_count = u16(data, sub_abs + 12)
        c2_count = u16(data, sub_abs + 14)
        return nil unless cov_off && vf1 && vf2 && cd1_off && cd2_off &&
          c1_count && c2_count

        size1 = value_record_size(vf1)
        size2 = value_record_size(vf2)
        record_size = size1 + size2
        raw = bytes(data, sub_abs + 16, c1_count * c2_count * record_size)
        return nil unless raw

        class1 = class_def_map(data, sub_abs + cd1_off)
        class2 = class_def_map(data, sub_abs + cd2_off)
        xoff = x_advance_offset(vf1)
        doff = x_adv_device_offset(vf1)
        matrix = {}
        device_cells = {}
        c1_count.times do |i|
          c2_count.times do |j|
            base = (i * c2_count + j) * record_size
            if xoff
              value = raw.byteslice(base + xoff, 2)&.unpack1("s>")
              matrix[[i, j]] = true if value && value != 0
            end
            next unless doff

            device = raw.byteslice(base + doff, 2)&.unpack1("n")
            device_cells[[i, j]] = sub_abs + device if device && device != 0
          end
        end
        { format: 2, class1: class1, class2: class2, matrix: matrix,
          device_cells: device_cells, c1_count: c1_count,
          c2_count: c2_count }
      end

      def kernel_has_kerning?(kernel, left, right)
        if kernel[:format] == 1
          kernel[:pairs].any? { |l, r| l == left && r == right }
        else
          c1 = kernel[:class1][left] || 0
          c2 = kernel[:class2][right] || 0
          c1 != 0 && c2 != 0 && kernel[:matrix][[c1, c2]] == true
        end
      end

      # Substitution pairs [lhs_gids, rhs_gids] for the given GSUB lookup
      # indices. Only SingleSubst subtables are decoded (formats 1 and 2);
      # other substitution types are skipped.
      def gsub_substitutions(data, lookup_indices)
        return [] if data.nil? || data.bytesize < 10

        lookup_list_offset = u16(data, 8)
        offsets = lookup_offsets(data, lookup_list_offset)
        return [] unless offsets

        out = []
        lookup_indices.each do |index|
          next if index >= offsets.length

          lookup = parse_lookup(data, lookup_list_offset, offsets[index])
          next unless lookup

          subtable_targets(data, lookup, 7).each do |type, abs|
            next unless type == 1

            out.concat(single_substitutions(data, abs))
          end
        end
        out
      end

      def single_substitutions(data, sub_abs)
        format_version = u16(data, sub_abs)
        cov_off = u16(data, sub_abs + 2)
        return [] unless cov_off

        glyphs = coverage_glyphs(data, sub_abs + cov_off)
        if format_version == 1
          delta = i16(data, sub_abs + 4)
          return [] unless delta

          glyphs.map do |gid|
            [[gid], [(gid + delta) & 0xFFFF]]
          end
        elsif format_version == 2
          count = u16(data, sub_abs + 4)
          return [] unless count

          raw = bytes(data, sub_abs + 6, count * 2)
          return [] unless raw

          substitutes = raw.unpack("n*")
          glyphs.zip(substitutes).filter_map do |lhs, rhs|
            rhs ? [[lhs], [rhs]] : nil
          end
        else
          []
        end
      end

      # ---- glyph names / outlier reporting --------------------------------

      def glyph_name(font, gid)
        GlyphNames.name(font, gid)
      end

      def bullet_list(items)
        lines = items.first(9).map { |item| "* #{item}" }
        remainder = items.length - lines.length
        lines << "... and #{remainder} others" if remainder.positive?
        lines.join("\n")
      end
    end
  end
end
