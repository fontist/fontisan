# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # Vhea strategy: patch numberOfVMetrics (offset 34) and
      # advanceHeightMax (offset 10) to match the subset's vmtx. The
      # source vmtx is walked directly so the result does not depend on
      # strategy execution order.
      class Vhea
        TAG = "vhea"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          source = RawBytes.fetch(context, TAG, table)
          RawBytes.fail!(TAG, "table is #{source.bytesize} bytes, need 36") if source.bytesize < 36

          vmtx = context.font.table_data["vmtx"]
          RawBytes.fail!(TAG, "vmtx table is missing") unless vmtx && !vmtx.empty?

          data = source.dup
          new_num = context.mapping.size
          RawBytes.fail!(TAG, "numGlyphs exceeds uint16") if new_num > 0xFFFF
          data[34, 2] = [new_num].pack("n")

          max_advance = compute_max_advance(context, vmtx)
          data[10, 2] = [max_advance].pack("n")
          data
        end

        def self.compute_max_advance(context, vmtx)
          num_src_glyphs = RawBytes.num_glyphs(context.font)
          num_long = RawBytes.u16(context.font.table_data["vhea"], 34, "vhea")
          RawBytes.fail!("vhea", "numberOfVMetrics must be >= 1") if num_long.zero?
          required = (num_long * 4) + ((num_src_glyphs - num_long) * 2)
          if vmtx.bytesize < required
            RawBytes.fail!(TAG, "vmtx table is #{vmtx.bytesize} bytes, need #{required}")
          end

          max = 0
          context.mapping.old_ids.each do |gid|
            next if gid >= num_src_glyphs

            advance = if gid < num_long
                        vmtx.byteslice(gid * 4, 2).unpack1("n")
                      else
                        vmtx.byteslice((num_long - 1) * 4, 2).unpack1("n")
                      end
            max = advance if advance > max
          end
          max
        end
        private_class_method :compute_max_advance
      end
    end
  end
end
