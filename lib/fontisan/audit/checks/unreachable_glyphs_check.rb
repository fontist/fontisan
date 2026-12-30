# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Glyphs must be reachable via cmap (including UVS), COLR, GSUB
      # substitutions or TrueType composite components.
      #
      # Port of Fontspector's `unreachable_glyphs` check.
      class UnreachableGlyphsCheck < Check
        def self.call(font)
          count = OutlineGeometry.glyph_count(font)
          glyphs = {}
          count.times { |gid| glyphs[gid] = true }

          OutlineGeometry.unicode_mappings(font).each do |pair|
            glyphs.delete(pair[1])
          end
          uvs_glyph_ids(font).each { |gid| glyphs.delete(gid) }
          colr_glyph_ids(font).each { |gid| glyphs.delete(gid) }
          LayoutData.substitutions(font).each do |pair|
            pair[1].each { |gid| glyphs.delete(gid) }
          end
          glyf_component_ids(font).each { |gid| glyphs.delete(gid) }
          glyphs.delete(0)

          return [] if glyphs.empty?

          names = GlyphNames.table(font)
          bullets = glyphs.keys.sort.map { |gid| "* #{names.name(gid)}" }
          [issue(
            severity: :warning,
            message: "The following glyphs could not be reached by codepoint " \
                     "or substitution rules:\n\n#{bullets.join("\n")}",
            location: "glyf",
          )]
        end

        # Glyph ids referenced by cmap format 14 (Unicode Variation
        # Sequences) non-default mappings.
        def self.uvs_glyph_ids(font)
          data = font.has_table?("cmap") ? font.table_data("cmap") : nil
          return [] unless data

          num_tables = LayoutData.u16(data, 2)
          return [] if num_tables.nil?

          ids = []
          num_tables.times do |i|
            rec = 4 + i * 8
            next if rec + 8 > data.bytesize

            off = LayoutData.u32(data, rec + 4)
            next if off.nil? || off + 10 > data.bytesize
            next unless LayoutData.u16(data, off) == 14

            count = LayoutData.u32(data, off + 6)
            next if count.nil?

            count.times do |j|
              r = off + 10 + j * 11
              next if r + 11 > data.bytesize

              non_default = LayoutData.u32(data, r + 7)
              next if non_default.nil? || non_default.zero?

              base = off + non_default
              n = LayoutData.u32(data, base)
              next if n.nil?

              n.times do |k|
                m = base + 4 + k * 5
                next if m + 5 > data.bytesize

                gid = LayoutData.u16(data, m + 3)
                ids << gid if gid
              end
            end
          end
          ids
        end
        private_class_method :uvs_glyph_ids

        # Glyph ids referenced by COLR v0 base/layer records and by COLR v1
        # BaseGlyphList/LayerList paints (direct PaintGlyph / PaintColrGlyph).
        def self.colr_glyph_ids(font)
          data = font.has_table?("COLR") ? font.table_data("COLR") : nil
          return [] unless data

          version = LayoutData.u16(data, 0)
          return [] if version.nil?

          ids = []
          num_base = LayoutData.u16(data, 2) || 0
          base_off = LayoutData.u32(data, 4) || 0
          layer_off = LayoutData.u32(data, 8) || 0
          num_layer = LayoutData.u16(data, 12) || 0
          num_base.times do |i|
            gid = LayoutData.u16(data, base_off + i * 6)
            ids << gid if gid
          end
          num_layer.times do |i|
            gid = LayoutData.u16(data, layer_off + i * 4)
            ids << gid if gid
          end
          if version == 1
            base_list = LayoutData.u32(data, 14) || 0
            layer_list = LayoutData.u32(data, 18) || 0
            if base_list.positive?
              count = LayoutData.u32(data, base_list) || 0
              count.times do |i|
                rec = base_list + 4 + i * 6
                gid = LayoutData.u16(data, rec)
                paint_off = LayoutData.u32(data, rec + 2) || 0
                ids << gid if gid
                ids.concat(paint_glyph_ref(data, base_list + paint_off))
              end
            end
            if layer_list.positive?
              count = LayoutData.u32(data, layer_list) || 0
              count.times do |i|
                paint_off = LayoutData.u32(data, layer_list + 4 + i * 4) || 0
                ids.concat(paint_glyph_ref(data, layer_list + paint_off))
              end
            end
          end
          ids
        end
        private_class_method :colr_glyph_ids

        def self.paint_glyph_ref(data, paint)
          format = LayoutData.u8(data, paint)
          return [] unless [10, 11].include?(format)

          gid = LayoutData.u16(data, paint + 1)
          gid ? [gid] : []
        end
        private_class_method :paint_glyph_ref

        # Component glyph ids of TrueType composite glyphs.
        def self.glyf_component_ids(font)
          return [] unless font.has_table?("glyf")

          accessor = GlyphAccessor.new(font)
          ids = []
          OutlineGeometry.glyph_count(font).times do |gid|
            glyph = begin
              accessor.glyph_for_id(gid)
            rescue StandardError
              nil
            end
            next unless glyph&.compound?

            glyph.components.each { |component| ids << component.glyph_index }
          end
          ids
        rescue StandardError
          []
        end
        private_class_method :glyf_component_ids

        def self.code
          :unreachable_glyphs
        end
      end
    end
  end
end
