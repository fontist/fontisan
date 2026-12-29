# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # BASE strategy: BASE is glyph-indexed through BaseCoord format 2
      # (referenceGlyph). Every structure has fixed-size records, so the
      # table is rewritten by patching BaseCoord tables in place without
      # moving any offsets. A BaseCoord whose reference glyph was dropped
      # is downgraded to format 1 (coordinate only) so no stale glyph ID
      # survives.
      class Base
        TAG = "BASE"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          out = data.dup
          walk(out, mapping: context.mapping, num_glyphs: nil, tag: TAG)
          out
        end

        def self.validate(data, num_glyphs:, tag: TAG)
          walk(data, mapping: nil, num_glyphs: num_glyphs, tag: tag)
        end

        class << self
          private

          def walk(data, mapping:, num_glyphs:, tag:)
            RawBytes.fail!(tag, "table too short") if data.bytesize < 8
            major = RawBytes.u16(data, 0, tag)
            minor = RawBytes.u16(data, 2, tag)
            unless major == 1 && [0, 1].include?(minor)
              RawBytes.fail!(tag, "unsupported BASE version #{major}.#{minor}")
            end
            if (minor == 1) && (data.bytesize < 12)
              RawBytes.fail!(tag, "v1.1 header truncated")
            end

            ctx = { data: data, mapping: mapping, num_glyphs: num_glyphs,
                    tag: tag, coords: {}, base_values: {}, min_max: {},
                    scripts: {} }
            [RawBytes.u16(data, 4, tag), RawBytes.u16(data, 6, tag)].each do |axis_off|
              next if axis_off.zero?

              walk_axis(ctx, axis_off)
            end
          end

          def check_offset(ctx, base, offset, min_bytes)
            abs = base + offset
            if offset.negative? || abs + min_bytes > ctx[:data].bytesize
              RawBytes.fail!(ctx[:tag], "offset #{abs} outside table")
            end
            abs
          end

          def require_bytes(ctx, abs, len)
            if abs.negative? || len.negative? || abs + len > ctx[:data].bytesize
              RawBytes.fail!(ctx[:tag], "range [#{abs}, #{abs + len}) outside table")
            end
          end

          def walk_axis(ctx, axis_off)
            check_offset(ctx, 0, axis_off, 4)
            tag_list_off = RawBytes.u16(ctx[:data], axis_off, ctx[:tag])
            script_list_off = RawBytes.u16(ctx[:data], axis_off + 2, ctx[:tag])
            if tag_list_off.positive?
              abs = check_offset(ctx, axis_off, tag_list_off, 2)
              count = RawBytes.u16(ctx[:data], abs, ctx[:tag])
              require_bytes(ctx, abs, 2 + (count * 4))
            end
            return if script_list_off.zero?

            list_abs = check_offset(ctx, axis_off, script_list_off, 2)
            count = RawBytes.u16(ctx[:data], list_abs, ctx[:tag])
            require_bytes(ctx, list_abs, 2 + (count * 6))
            count.times do |i|
              rec = list_abs + 2 + (i * 6)
              script_off = RawBytes.u16(ctx[:data], rec + 4, ctx[:tag])
              script_abs = check_offset(ctx, list_abs, script_off, 6)
              walk_script(ctx, script_abs)
            end
          end

          def walk_script(ctx, abs)
            return if ctx[:scripts][abs]

            ctx[:scripts][abs] = true
            base_values_off = RawBytes.u16(ctx[:data], abs, ctx[:tag])
            min_max_off = RawBytes.u16(ctx[:data], abs + 2, ctx[:tag])
            require_bytes(ctx, abs, 6)
            lang_count = RawBytes.u16(ctx[:data], abs + 4, ctx[:tag])
            require_bytes(ctx, abs, 6 + (lang_count * 6))
            walk_base_values(ctx, abs + base_values_off) if base_values_off.positive?
            walk_min_max(ctx, abs + min_max_off) if min_max_off.positive?
            lang_count.times do |i|
              rec = abs + 6 + (i * 6)
              off = RawBytes.u16(ctx[:data], rec + 4, ctx[:tag])
              walk_min_max(ctx, abs + off) if off.positive?
            end
          end

          def walk_base_values(ctx, abs)
            return if ctx[:base_values][abs]

            ctx[:base_values][abs] = true
            require_bytes(ctx, abs, 4)
            _default_index = RawBytes.u16(ctx[:data], abs, ctx[:tag])
            count = RawBytes.u16(ctx[:data], abs + 2, ctx[:tag])
            require_bytes(ctx, abs, 4 + (count * 2))
            count.times do |i|
              off = RawBytes.u16(ctx[:data], abs + 4 + (i * 2), ctx[:tag])
              walk_base_coord(ctx, abs + off) if off.positive?
            end
          end

          def walk_min_max(ctx, abs)
            return if ctx[:min_max][abs]

            ctx[:min_max][abs] = true
            require_bytes(ctx, abs, 6)
            min_off = RawBytes.u16(ctx[:data], abs, ctx[:tag])
            max_off = RawBytes.u16(ctx[:data], abs + 2, ctx[:tag])
            count = RawBytes.u16(ctx[:data], abs + 4, ctx[:tag])
            require_bytes(ctx, abs, 6 + (count * 8))
            walk_base_coord(ctx, abs + min_off) if min_off.positive?
            walk_base_coord(ctx, abs + max_off) if max_off.positive?
            count.times do |i|
              rec = abs + 6 + (i * 8)
              lo = RawBytes.u16(ctx[:data], rec + 4, ctx[:tag])
              hi = RawBytes.u16(ctx[:data], rec + 6, ctx[:tag])
              walk_base_coord(ctx, abs + lo) if lo.positive?
              walk_base_coord(ctx, abs + hi) if hi.positive?
            end
          end

          def walk_base_coord(ctx, abs)
            return if ctx[:coords][abs]

            ctx[:coords][abs] = true
            format = RawBytes.u16(ctx[:data], abs, ctx[:tag])
            case format
            when 1
              check_offset(ctx, 0, abs, 4)
            when 2
              check_offset(ctx, 0, abs, 8)
              ref = RawBytes.u16(ctx[:data], abs + 4, ctx[:tag])
              if ctx[:mapping]
                new_gid = ctx[:mapping].new_id(ref)
                if new_gid
                  ctx[:data][abs + 4, 2] = [new_gid].pack("n")
                else
                  ctx[:data][abs, 2] = [1].pack("n")
                end
              elsif ref >= ctx[:num_glyphs]
                RawBytes.fail!(ctx[:tag], "BaseCoord glyph #{ref} >= numGlyphs")
              end
            when 3
              check_offset(ctx, 0, abs, 6)
              device_off = RawBytes.u16(ctx[:data], abs + 4, ctx[:tag])
              if device_off.positive?
                dev_abs = abs + device_off
                check_offset(ctx, 0, dev_abs, 6)
              end
            else
              RawBytes.fail!(ctx[:tag], "unsupported BaseCoord format #{format}")
            end
          end
        end
      end
    end
  end
end
