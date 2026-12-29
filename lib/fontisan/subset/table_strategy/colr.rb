# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # COLR (version 0) strategy: filters base-glyph and layer records to
      # the subset and remaps both glyph IDs. Layers of a retained base
      # glyph are added to the glyph closure before mapping is built.
      #
      # COLR version 1 is not handled here and fails closed with a clear
      # SubsettingError instead of passing stale glyph IDs through.
      class Colr
        TAG = "COLR"

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          parsed = parse(data, TAG)
          mapping = context.mapping

          new_layers = []
          new_bases = []
          parsed[:bases].each do |base|
            new_gid = mapping.new_id(base[:glyph_id])
            next unless new_gid

            layers = []
            base[:layers].each do |layer_gid, palette|
              mapped = mapping.new_id(layer_gid)
              layers << [mapped, palette] if mapped
            end
            next if layers.empty?

            new_bases << { glyph_id: new_gid, layers: layers }
          end
          return nil if new_bases.empty?

          new_bases.sort_by! { |b| b[:glyph_id] }
          new_bases.each do |b|
            b[:first_layer] = new_layers.size
            b[:num_layers] = b[:layers].size
            new_layers.concat(b[:layers])
          end

          out = String.new(encoding: Encoding::BINARY)
          base_off = 14
          layer_off = base_off + (new_bases.size * 6)
          out << [0, new_bases.size, base_off, layer_off, new_layers.size].pack("nnNNn")
          new_bases.each do |b|
            out << [b[:glyph_id], b[:first_layer], b[:num_layers]].pack("n3")
          end
          new_layers.each { |gid, palette| out << [gid, palette].pack("n2") }
          out
        end

        # Expand +glyphs+ with the layers of retained COLR v0 base glyphs.
        def self.closure_glyphs(raw, glyphs, num_glyphs)
          parsed = parse(raw, TAG)
          base_map = {}
          parsed[:bases].each do |base|
            base[:layers].each do |layer|
              layer_gid = layer.first
              if layer_gid >= num_glyphs
                RawBytes.fail!(TAG, "layer glyph #{layer_gid} >= numGlyphs")
              end
            end
            base_map[base[:glyph_id]] = base[:layers].map(&:first)
          end
          queue = glyphs.keys.dup
          until queue.empty?
            gid = queue.pop
            (base_map[gid] || []).each do |layer_gid|
              next if glyphs[layer_gid]

              glyphs[layer_gid] = true
              queue << layer_gid
            end
          end
        end

        def self.validate(data, num_glyphs:, tag: TAG)
          parsed = parse(data, tag)
          prev = nil
          parsed[:bases].each do |base|
            gid = base[:glyph_id]
            RawBytes.fail!(tag, "base glyph #{gid} >= numGlyphs") if gid >= num_glyphs
            RawBytes.fail!(tag, "base glyph records not sorted") if prev && gid <= prev

            prev = gid
            base[:layers].each do |layer|
              if layer.first >= num_glyphs
                RawBytes.fail!(tag, "layer glyph #{layer.first} >= numGlyphs")
              end
            end
          end
        end

        class << self
          private

          def parse(data, tag)
            RawBytes.fail!(tag, "table too short") if data.bytesize < 14
            version = RawBytes.u16(data, 0, tag)
            unless version.zero?
              RawBytes.fail!(tag, "unsupported COLR version #{version} (only version 0 is supported)")
            end

            num_base = RawBytes.u16(data, 2, tag)
            base_off = RawBytes.u32(data, 4, tag)
            layer_off = RawBytes.u32(data, 8, tag)
            num_layer = RawBytes.u16(data, 12, tag)
            if base_off + (num_base * 6) > data.bytesize
              RawBytes.fail!(tag, "base glyph records run past table")
            end
            if layer_off + (num_layer * 4) > data.bytesize
              RawBytes.fail!(tag, "layer records run past table")
            end

            layers = Array.new(num_layer) do |i|
              off = layer_off + (i * 4)
              [RawBytes.u16(data, off, tag), RawBytes.u16(data, off + 2, tag)]
            end
            bases = Array.new(num_base) do |i|
              off = base_off + (i * 6)
              first = RawBytes.u16(data, off + 2, tag)
              count = RawBytes.u16(data, off + 4, tag)
              if first + count > num_layer
                RawBytes.fail!(tag, "base glyph layer range exceeds layer records")
              end

              { glyph_id: RawBytes.u16(data, off, tag),
                layers: layers[first, count] }
            end
            { bases: bases }
          end
        end
      end
    end
  end
end
