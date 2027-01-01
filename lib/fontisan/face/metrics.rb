# frozen_string_literal: true

module Fontisan
  module Face
    # Line metrics, vertical metrics (`vmtx`, `vhea`, `VORG`), the ideographic
    # em box (`BASE`, else OS/2 / cap height) and the ideographic character
    # face (ICF) box.
    #
    # Mirrors DesignCraft `crates/fonts/src/vertical.rs` and
    # `fontdb/face.rs`, and fontisan-rs `sfnt::metrics` (commit f141dd47 / #81).
    module Metrics
      # Line metrics of a face at its default instance, in font units.
      LineMetrics = Struct.new(
        :units_per_em, :ascent, :descent, :leading, :typo_ascent,
        :cap_height, :x_height,
        keyword_init: true
      )

      # Where a face's em box comes from, as lowercase names in JSON.
      EM_BOX_SOURCES = %w[ideographic cap_height assumed].freeze

      module_function

      # Line metrics at the default instance, or nil when the font has no
      # usable `head` table.
      #
      # @param font [Fontisan::SfntFont]
      # @return [LineMetrics, nil]
      def line_metrics(font)
        head = table(font, "head")
        return nil unless head

        upem = [head.units_per_em.to_i, 1].max.to_f
        hhea = table(font, "hhea")
        os2 = table(font, "OS/2")
        use_typo = !os2.nil? && (os2.fs_selection.to_i & 0x0080) != 0
        ascent = 0.0
        descent = 0.0
        leading = 0.0
        used_typo = false
        if os2 && use_typo
          ascent = os2.s_typo_ascender.to_f
          descent = os2.s_typo_descender.to_f
          leading = os2.s_typo_line_gap.to_f
          used_typo = true
        end
        unless used_typo
          if hhea
            ascent = hhea.ascent.to_f
            descent = hhea.descent.to_f
            leading = hhea.line_gap.to_f
          end
          if ascent.zero? && descent.zero? && os2
            if os2.s_typo_ascender.to_i != 0 || os2.s_typo_descender.to_i != 0
              ascent = os2.s_typo_ascender.to_f
              descent = os2.s_typo_descender.to_f
              leading = os2.s_typo_line_gap.to_f
            else
              ascent = os2.us_win_ascent.to_f
              descent = -os2.us_win_descent.to_f
            end
          end
        end
        # The ascent is above the baseline and the descent below it; broken
        # fonts sometimes store the sign the other way, so take each by size.
        ascent = ascent.abs
        descent = -descent.abs

        typo_ascent = plausible(os2&.s_typo_ascender&.to_f, upem) || ascent
        # The OS/2 v2+ height fields are read from the table bytes: the Os2
        # class's conditional accessors call `super` into BinData, which a
        # non-main Ractor cannot do.
        declared_x, declared_cap = os2_v2_heights(font)
        cap_height = plausible(declared_cap, upem) ||
          measured_top(font, ["H", "I", "E", "T"], upem) ||
          (ascent * 0.72)
        x_height = plausible(declared_x, upem) ||
          measured_top(font, ["x", "z", "v"], upem) ||
          (ascent * 0.5)

        LineMetrics.new(
          units_per_em: upem,
          ascent: ascent,
          descent: descent,
          leading: leading,
          typo_ascent: typo_ascent,
          cap_height: cap_height,
          x_height: x_height,
        )
      end

      # The ideographic em box (top, bottom) in font units, y up.
      #
      # @param font [Fontisan::SfntFont]
      # @return [Array(Float, Float)]
      def em_box(font)
        em_box_with_source(font)[0]
      end

      # The em box (top, bottom) and where it came from ("ideographic",
      # "cap_height" or "assumed").
      #
      # @return [Array(Array(Float, Float), String)]
      def em_box_with_source(font)
        upem = head_upem(font)
        fallback = [[upem * 0.88, upem * -0.12], "assumed"]
        box = base_em_box(font, upem)
        return [box, "ideographic"] if box

        family = Names.read(font)&.family.to_s
        cjk = Group.classify(font, family).group != "western"
        os2 = table(font, "OS/2")
        typo_top = nil
        if cjk && os2
          asc = os2.s_typo_ascender.to_f
          desc = os2.s_typo_descender.to_f
          typo_top = asc if asc - desc == upem && asc.positive? && asc <= upem
        end
        top = typo_top || begin
          _, declared = os2_v2_heights(font)
          cap = plausible(declared, upem) || measured_top(font, ["H"], upem)
          cap ? (upem + cap) / 2.0 : nil
        end
        source = typo_top ? "ideographic" : "cap_height"
        top ? [[top, top - upem], source] : fallback
      end

      # The em box when the font's tables give it, nil for the 0.88 em
      # fallback.
      #
      # @return [Array(Float, Float), nil]
      def declared_em_box(font)
        box, source = em_box_with_source(font)
        source == "assumed" ? nil : box
      end

      # The em box when it is the font's own ideographic em box (`BASE`, or a
      # CJK font's one-em typo ascender and descender); nil for a font that has
      # none.
      #
      # @return [Array(Float, Float), nil]
      def ideographic_em_box(font)
        box, source = em_box_with_source(font)
        source == "ideographic" ? box : nil
      end

      # The ideographic character face (ICF) box (top, bottom) in font units,
      # y up: `BASE` `icft`/`icfb` (one of them alone is mirrored inside the
      # em box), else the em box inset by 5% of the em at the top and bottom.
      #
      # @return [Array(Float, Float)]
      def icf_box(font)
        top, bottom = em_box(font)
        base = base_box(font, "icfb", "icft")
        box = nil
        if base
          b, t = base
          if !b.nil? && !t.nil?
            box = [t.to_f, b.to_f]
          elsif !b.nil?
            box = [top - (b - bottom), b.to_f]
          elsif !t.nil?
            box = [t.to_f, bottom + (top - t)]
          end
        end
        box = nil unless box && box[0].finite? && box[1].finite? && box[0] > box[1]
        return box if box

        inset = (top - bottom) * 0.05
        [top - inset, bottom + inset]
      end

      # Vertical advance (down the line) of glyph +gid+ in font units: `vmtx`,
      # else one em.
      #
      # @param font [Fontisan::SfntFont]
      # @param gid [Integer]
      # @return [Float]
      def v_advance(font, gid)
        advances = vmtx_profile(font)
        return head_upem(font) unless advances

        metric = vmtx_metric(advances, gid)
        return metric[:advance_height].to_f if metric

        advances[:v_metrics].last ? advances[:v_metrics].last[:advance_height].to_f : head_upem(font)
      end

      # Height of glyph +gid+'s vertical origin above its baseline in font
      # units: `VORG`, else its top plus its `vmtx` top side bearing, else the
      # em box top.
      #
      # @param font [Fontisan::SfntFont]
      # @param gid [Integer]
      # @return [Float]
      def v_origin(font, gid)
        vorg = vorg_data(font)
        return vorg_origin(vorg, gid).to_f if vorg

        advances = vmtx_profile(font)
        metric = advances && vmtx_metric(advances, gid)
        if metric
          top = glyph_y_max(font, gid)
          return top.to_f + metric[:tsb].to_f if top
        end
        em_box(font)[0]
      end

      # ---- helpers -------------------------------------------------------

      # A plausible height: above 0 and at most 4 em.
      def plausible(value, upem)
        value if value&.positive? && value <= 4.0 * upem
      end

      # `head.unitsPerEm` at least 1, else 1.0.
      def head_upem(font)
        head = table(font, "head")
        return 1.0 unless head

        [head.units_per_em.to_i, 1].max.to_f
      end

      # The top of the first of +chars+ the font has a non-empty outline for,
      # in font units: the highest on-curve point of its outline, if
      # plausible.
      def measured_top(font, chars, upem)
        chars.each do |char|
          gid = glyph_for(font, char)
          next if gid.zero?

          contours = outline_contours(font, gid)
          next unless contours

          top = nil
          contours.each do |contour|
            contour[:points].each do |p|
              next unless p[:on_curve]

              top = top.nil? ? p[:y].to_f : [top, p[:y].to_f].max
            end
          end
          if top.nil?
            contours.each do |contour|
              contour[:points].each do |p|
                top = top.nil? ? p[:y].to_f : [top, p[:y].to_f].max
              end
            end
          end
          value = plausible(top, upem)
          return value if value
        end
        nil
      end

      # The bounding-box top (`y_max`) of glyph +gid+ in font units.
      def glyph_y_max(font, gid)
        return nil unless glyph_in_range?(font, gid)

        if font.has_table?("glyf") && font.has_table?("loca")
          glyph = GlyphAccessor.new(font).glyph_for_id(gid)
          return glyph ? glyph.y_max.to_f : nil
        end
        contours = outline_contours(font, gid)
        return nil unless contours

        top = nil
        contours.each do |contour|
          contour[:points].each do |p|
            top = top.nil? ? p[:y].to_f : [top, p[:y].to_f].max
          end
        end
        top
      rescue StandardError
        nil
      end

      def glyph_in_range?(font, gid)
        maxp = table(font, "maxp")
        return false unless maxp

        gid < maxp.num_glyphs.to_i
      rescue StandardError
        false
      end

      # The glyph's outline as [{points: [{x:, y:, on_curve:}], cubic: bool}]
      # or nil when it cannot be read (or is empty).
      def outline_contours(font, gid)
        outline = OutlineExtractor.new(font).extract(gid)
        return nil unless outline

        cubic = !(font.has_table?("glyf") && font.has_table?("loca"))
        Array(outline.contours).map do |contour|
          points = contour.map do |p|
            { x: p[:x].to_f, y: p[:y].to_f, on_curve: !!p[:on_curve] }
          end
          { points: points, cubic: cubic }
        end
      rescue StandardError
        nil
      end

      def glyph_for(font, char)
        cmap = table(font, "cmap")
        return 0 unless cmap

        cmap.unicode_mappings[char.ord].to_i
      rescue StandardError
        0
      end

      # The OS/2 version 2+ sxHeight and sCapHeight fields, as floats (nil
      # below version 2 or when the table is too short). Read from the raw
      # bytes so a non-main Ractor never calls Os2's `super`-based accessors.
      def os2_v2_heights(font)
        data = raw_table(font, "OS/2")
        return [nil, nil] unless data && data.bytesize >= 96

        version = u16_at(data, 0) || 0
        return [nil, nil] if version < 2

        [signed16_at(data, 86)&.to_f, signed16_at(data, 88)&.to_f]
      end

      def signed16_at(data, offset)
        return nil if offset + 2 > data.bytesize

        value = data.byteslice(offset, 2).unpack1("n")
        value >= 0x8000 ? value - 0x10000 : value
      end

      # The em box from the `BASE` table's horizontal axis: the Han script's
      # values, else the default script's, else the first script's that has
      # them.
      def base_em_box(font, upem)
        pair = base_box(font, "ideo", "idtp")
        return nil unless pair

        bottom, top = pair
        if !bottom.nil? && !top.nil?
          top > bottom ? [top.to_f, bottom.to_f] : nil
        elsif !bottom.nil?
          [bottom + upem, bottom.to_f]
        elsif !top.nil?
          [top.to_f, top - upem]
        end
      end

      # The `y` coordinate of the horizontal `BASE` axis for +bottom_tag+ and
      # +top_tag+ from the Han script's values, else the default script's, else
      # the first script's that has either. Returns [bottom, top] (either nil)
      # or nil when neither baseline is in the tag list.
      def base_box(font, bottom_tag, top_tag)
        data = raw_table(font, "BASE")
        return nil unless data

        horiz_off = u16_at(data, 4)
        return nil if horiz_off.nil? || horiz_off.zero?

        axis = data.byteslice(horiz_off..)
        return nil unless axis

        tag_list_off = u16_at(axis, 0)
        script_list_off = u16_at(axis, 2)
        return nil if tag_list_off.nil? || script_list_off.nil?
        return nil if tag_list_off.zero? || script_list_off.zero?

        tag_list = axis.byteslice(tag_list_off..)
        return nil unless tag_list

        tag_count = u16_at(tag_list, 0)
        return nil if tag_count.nil?

        run_len = tag_count * 4
        tag_run = tag_list.byteslice(2, run_len)
        return nil unless tag_run && tag_run.bytesize == run_len

        tags = tag_run.bytes.each_slice(4).map { |b| b.pack("C*").force_encoding("UTF-8") }
        bottom_index = tags.index(bottom_tag)
        top_index = tags.index(top_tag)
        return nil if bottom_index.nil? && top_index.nil?

        scripts = axis.byteslice(script_list_off..)
        return nil unless scripts

        record_count = u16_at(scripts, 0)
        return nil if record_count.nil?

        rec_len = record_count * 6
        rec_run = scripts.byteslice(2, rec_len)
        return nil unless rec_run && rec_run.bytesize == rec_len

        records = rec_run.bytes.each_slice(6).map do |r|
          [r[0, 4].pack("C*").force_encoding("UTF-8"), (r[4] << 8) | r[5]]
        end
        rank = ->(tag) { ["hani", "kana", "DFLT"].index(tag) || 3 }
        offsets = records.each_with_index.sort_by { |(tag, _), idx| [rank.call(tag), idx] }
          .map { |(_, offset), _| offset }
        offsets.each do |offset|
          script = scripts.byteslice(offset..)
          next unless script

          values_off = u16_at(script, 0)
          next if values_off.nil? || values_off.zero?

          values = script.byteslice(values_off..)
          next unless values

          coord_count = u16_at(values, 2)
          next if coord_count.nil?

          coord = lambda do |idx|
            next nil if idx.nil? || idx >= coord_count

            off = u16_at(values, 4 + (idx * 2))
            next nil if off.nil?

            c = values.byteslice(off..)
            next nil if c.nil? || c.bytesize < 4

            value = (c.getbyte(2) << 8) | c.getbyte(3)
            value >= 0x8000 ? value - 0x10000 : value
          end
          pair = [coord.call(bottom_index), coord.call(top_index)]
          return pair if pair[0] || pair[1]
        end
        nil
      end

      # The parsed VORG table data: {default_y:, entries: [[gid, y], ...]}.
      def vorg_data(font)
        data = raw_table(font, "VORG")
        return nil unless data && data.bytesize >= 8

        default_y = (data.getbyte(4) << 8) | data.getbyte(5)
        default_y -= 0x10000 if default_y >= 0x8000
        count = (data.getbyte(6) << 8) | data.getbyte(7)
        available = (data.bytesize - 8) / 4
        n = [count, available].min
        entries = []
        n.times do |i|
          at = 8 + (i * 4)
          gid = (data.getbyte(at) << 8) | data.getbyte(at + 1)
          y = (data.getbyte(at + 2) << 8) | data.getbyte(at + 3)
          y -= 0x10000 if y >= 0x8000
          entries << [gid, y]
        end
        { default_y: default_y, entries: entries }
      end

      def vorg_origin(vorg, gid)
        return vorg[:default_y] if gid > 0xFFFF

        entry = vorg[:entries].find { |entry_gid, _| entry_gid == gid }
        entry ? entry[1] : vorg[:default_y]
      end

      # The parsed vertical metrics from `vmtx` when the font has a usable
      # `vhea`/`vmtx` pair, as fontisan-rs `Font::vmtx_profile`; nil otherwise
      # (vertical advances then fall back to one em).
      def vmtx_profile(font)
        return nil unless font.has_table?("vmtx") && font.has_table?("vhea")

        vhea = table(font, "vhea")
        maxp = table(font, "maxp")
        raw = raw_table(font, "vmtx")
        return nil unless vhea && maxp && raw

        n = vhea.number_of_long_ver_metrics.to_i
        num_glyphs = maxp.num_glyphs.to_i
        return nil if n < 1 || num_glyphs < 1 || n > num_glyphs
        return nil if n * 4 > raw.bytesize

        v_metrics = Array.new(n) do |i|
          slice = raw.byteslice(i * 4, 4)
          advance, tsb = slice.unpack("ns>")
          { advance_height: advance, tsb: tsb }
        end
        tsb_count = num_glyphs - n
        return nil if (n * 4) + (tsb_count * 2) > raw.bytesize

        tsbs = Array.new(tsb_count) do |j|
          raw.byteslice((n * 4) + (j * 2), 2).unpack1("s>")
        end
        { num_glyphs: num_glyphs, v_metrics: v_metrics, top_side_bearings: tsbs }
      rescue StandardError
        nil
      end

      # One glyph's vertical metric from the desktop profile, exactly as
      # `VmtxProfile::metric_for`: nil past numGlyphs, the last long advance
      # with a trailing top side bearing past the long array.
      def vmtx_metric(profile, gid)
        return nil if gid.negative? || gid >= profile[:num_glyphs]

        metric = profile[:v_metrics][gid]
        return metric if metric

        last = profile[:v_metrics].last
        return nil unless last

        tsb = profile[:top_side_bearings][gid - profile[:v_metrics].length]
        return nil if tsb.nil?

        { advance_height: last[:advance_height], tsb: tsb }
      end

      def table(font, tag)
        return nil unless font.has_table?(tag)

        font.table(tag)
      rescue StandardError
        nil
      end

      # The raw bytes of +tag+, loading it first when the font is lazy: the
      # parsed table keeps the whole table data (`raw_data`).
      def raw_table(font, tag)
        return nil unless font.has_table?(tag)

        table = font.table(tag)
        return nil unless table

        data = if table.respond_to?(:raw_data) && table.raw_data
                 table.raw_data
               else
                 font.table_data(tag)
               end
        data.nil? || data.empty? ? nil : data.b
      rescue StandardError
        nil
      end

      def u16_at(data, offset)
        return nil if offset + 2 > data.bytesize

        data.byteslice(offset, 2).unpack1("n")
      end
    end
  end
end
