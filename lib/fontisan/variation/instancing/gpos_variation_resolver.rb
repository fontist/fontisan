# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Resolves GPOS VariationIndex references (ValueRecord devices and Anchor
      # format 3 device tables) at a normalized location. The resolution is
      # in-place: the variation delta is added to the base coordinate/advance
      # and the device offset is zeroed, so the lookup data keeps its layout.
      class GposVariationResolver
        include BinaryHelpers

        # @param data [String] raw GPOS table
        # @param store [ItemVariationStore, nil] GDEF ItemVariationStore
        # @param norm [Array<Float>] normalized coordinates (fvar order)
        def initialize(data, store, norm)
          @data = data
          @store = store
          @norm = norm
        end

        # @return [String] GPOS bytes with variation devices resolved
        def resolve
          return @data unless @data && @data.bytesize >= 10

          @out = @data.dup
          lookup_list = u16(@out, 8)
          count = u16(@out, lookup_list)
          count.times do |i|
            offset = u16(@out, lookup_list + 2 + (i * 2))
            resolve_lookup(lookup_list + offset) unless offset.zero?
          end
          @out
        end

        private

        def resolve_lookup(offset)
          type = u16(@out, offset)
          sub_count = u16(@out, offset + 4)
          sub_count.times do |i|
            sub_offset = u16(@out, offset + 6 + (i * 2))
            next if sub_offset.zero?

            resolve_subtable(type, offset + sub_offset)
          end
        end

        def resolve_subtable(type, offset, depth = 0)
          if type == 9
            resolve_extension(offset, depth)
            return
          end

          case type
          when 1 then resolve_single_pos(offset)
          when 2 then resolve_pair_pos(offset)
          when 3 then resolve_cursive_pos(offset)
          when 4 then resolve_mark_base(offset)
          when 5 then resolve_mark_lig(offset)
          when 6 then resolve_mark_mark(offset)
          end
        end

        def resolve_extension(offset, depth)
          return if depth >= 4
          return unless u16(@out, offset) == 1

          inner_type = u16(@out, offset + 2)
          inner_offset = u32(@out, offset + 4)
          resolve_subtable(inner_type, offset + inner_offset, depth + 1)
        end

        def resolve_single_pos(offset)
          format = u16(@out, offset)
          value_format = u16(@out, offset + 4)
          if format == 1
            resolve_value_record(offset + 6, value_format, offset)
          elsif format == 2
            count = u16(@out, offset + 6)
            size = value_record_size(value_format)
            count.times do |i|
              resolve_value_record(offset + 8 + (i * size), value_format, offset)
            end
          end
        end

        def resolve_pair_pos(offset)
          case u16(@out, offset)
          when 1 then resolve_pair_pos_format1(offset)
          when 2 then resolve_pair_pos_format2(offset)
          end
        end

        def resolve_pair_pos_format1(offset)
          value_format1 = u16(@out, offset + 4)
          value_format2 = u16(@out, offset + 6)
          count = u16(@out, offset + 8)
          size1 = value_record_size(value_format1)
          size2 = value_record_size(value_format2)
          count.times do |i|
            set_offset = u16(@out, offset + 10 + (i * 2))
            set_abs = offset + set_offset
            records = u16(@out, set_abs)
            pos = set_abs + 2
            records.times do
              resolve_value_record(pos + 2, value_format1, set_abs)
              resolve_value_record(pos + 2 + size1, value_format2, set_abs)
              pos += 2 + size1 + size2
            end
          end
        end

        def resolve_pair_pos_format2(offset)
          value_format1 = u16(@out, offset + 4)
          value_format2 = u16(@out, offset + 6)
          class1_count = u16(@out, offset + 12)
          class2_count = u16(@out, offset + 14)
          size1 = value_record_size(value_format1)
          size2 = value_record_size(value_format2)
          pos = offset + 16
          (class1_count * class2_count).times do
            resolve_value_record(pos, value_format1, offset)
            resolve_value_record(pos + size1, value_format2, offset)
            pos += size1 + size2
          end
        end

        def resolve_cursive_pos(offset)
          return unless u16(@out, offset) == 1

          count = u16(@out, offset + 4)
          count.times do |i|
            record = offset + 6 + (i * 4)
            [u16(@out, record), u16(@out, record + 2)].each do |anchor_offset|
              resolve_anchor(offset + anchor_offset) unless anchor_offset.zero?
            end
          end
        end

        def resolve_mark_base(offset)
          return unless u16(@out, offset) == 1

          class_count = u16(@out, offset + 6)
          resolve_mark_array(offset + u16(@out, offset + 8))
          resolve_base_array(offset + u16(@out, offset + 10), class_count)
        end

        def resolve_mark_lig(offset)
          return unless u16(@out, offset) == 1

          class_count = u16(@out, offset + 6)
          resolve_mark_array(offset + u16(@out, offset + 8))
          resolve_ligature_array(offset + u16(@out, offset + 10), class_count)
        end

        def resolve_mark_mark(offset)
          return unless u16(@out, offset) == 1

          class_count = u16(@out, offset + 6)
          resolve_mark_array(offset + u16(@out, offset + 8))
          resolve_mark2_array(offset + u16(@out, offset + 10), class_count)
        end

        def resolve_mark_array(offset)
          count = u16(@out, offset)
          count.times do |i|
            anchor_offset = u16(@out, offset + 2 + (i * 4) + 2)
            resolve_anchor(offset + anchor_offset) unless anchor_offset.zero?
          end
        end

        def resolve_base_array(offset, class_count)
          count = u16(@out, offset)
          count.times do |i|
            class_count.times do |k|
              anchor_offset = u16(@out, offset + 2 + (((i * class_count) + k) * 2))
              resolve_anchor(offset + anchor_offset) unless anchor_offset.zero?
            end
          end
        end

        def resolve_ligature_array(offset, class_count)
          count = u16(@out, offset)
          count.times do |i|
            attach_offset = u16(@out, offset + 2 + (i * 2))
            attach_abs = offset + attach_offset
            components = u16(@out, attach_abs)
            components.times do |c|
              class_count.times do |k|
                anchor_offset = u16(@out, attach_abs + 2 +
                                   (((c * class_count) + k) * 2))
                resolve_anchor(attach_abs + anchor_offset) unless anchor_offset.zero?
              end
            end
          end
        end

        def resolve_mark2_array(offset, class_count)
          count = u16(@out, offset)
          count.times do |i|
            class_count.times do |k|
              anchor_offset = u16(@out, offset + 2 + (((i * class_count) + k) * 2))
              resolve_anchor(offset + anchor_offset) unless anchor_offset.zero?
            end
          end
        end

        def resolve_anchor(offset)
          return unless u16(@out, offset) == 3

          x_device = u16(@out, offset + 6)
          y_device = u16(@out, offset + 8)
          [[x_device, 2, 6], [y_device, 4, 8]].each do |device_offset, coord_pos, device_pos|
            next if device_offset.zero?

            device_abs = offset + device_offset
            next unless variation_index_at?(device_abs)

            add_delta(offset + coord_pos, variation_delta(device_abs))
            @out[offset + device_pos, 2] = [0].pack("n")
          end
        end

        def resolve_value_record(position, format, device_base)
          cursor = position
          value_positions = {}
          8.times do |bit|
            next if (format & (1 << bit)).zero?

            if bit < 4
              value_positions[bit] = cursor
            else
              resolve_value_device(cursor, device_base, value_positions[bit - 4])
            end
            cursor += 2
          end
        end

        def resolve_value_device(offset_pos, device_base, value_pos)
          device_offset = u16(@out, offset_pos)
          return if device_offset.zero?

          device_abs = device_base + device_offset
          return unless variation_index_at?(device_abs)

          add_delta(value_pos, variation_delta(device_abs)) if value_pos
          @out[offset_pos, 2] = [0].pack("n")
        end

        def add_delta(position, delta)
          return unless position
          return if delta.zero?

          current = i16(@out, position)
          @out[position, 2] = [clamp_i16(current + delta)].pack("s>")
        end

        def variation_index_at?(abs)
          return false if abs.negative? || abs + 6 > @out.bytesize

          u16(@out, abs + 4) == 0x8000
        end

        def variation_delta(device_abs)
          return 0 unless @store

          outer = u16(@out, device_abs)
          inner = u16(@out, device_abs + 2)
          ot_round(@store.delta(outer, inner, @norm))
        end

        def value_record_size(format)
          (format & 0x00FF).to_s(2).count("1") * 2
        end
      end
    end
  end
end
