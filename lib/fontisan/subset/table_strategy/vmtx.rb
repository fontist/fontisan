# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # Vmtx strategy: emit one vertical metric per new glyph ID, in new-GID
      # order (empty slots left by retain_gids get 0 metrics). The source
      # vmtx is indexed by the source vhea's numberOfVMetrics count.
      class Vmtx
        TAG = "vmtx"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          _ = table
          font = context.font
          vhea = font.table_data["vhea"]
          RawBytes.fail!(TAG, "vhea table is missing") unless vhea && !vhea.empty?

          source = RawBytes.fetch(context, TAG, table)
          num_src_glyphs = RawBytes.num_glyphs(font)
          num_long = RawBytes.u16(vhea, 34, "vhea")
          RawBytes.fail!("vhea", "numberOfVMetrics must be >= 1") if num_long.zero?
          RawBytes.fail!(TAG, "numberOfVMetrics exceeds numGlyphs") if num_long > num_src_glyphs

          required = (num_long * 4) + ((num_src_glyphs - num_long) * 2)
          if source.bytesize < required
            RawBytes.fail!(TAG, "table is #{source.bytesize} bytes, need #{required}")
          end

          data = String.new(encoding: Encoding::BINARY)
          context.mapping.size.times do |new_gid|
            old_gid = context.mapping.old_id(new_gid)
            if old_gid.nil? || old_gid >= num_src_glyphs
              data << [0, 0].pack("nn")
              next
            end

            data << read_metric(source, old_gid, num_long)
          end
          data
        end

        def self.read_metric(source, gid, num_long)
          if gid < num_long
            source.byteslice(gid * 4, 4)
          else
            advance = source.byteslice((num_long - 1) * 4, 2)
            tsb = source.byteslice((num_long * 4) + ((gid - num_long) * 2), 2)
            advance + tsb
          end
        end
        private_class_method :read_metric
      end
    end
  end
end
