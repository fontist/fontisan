# frozen_string_literal: true

module Fontisan
  module Audit
    # GSUB substitution for the Fontspector parity checks that compare shaped
    # glyph sequences (`soft_dotted`). It mirrors fontisan-rs's `Font::shape`
    # GSUB path, itself a port of HarfBuzz's Latin default shaping:
    # script selection (`latn`, `DFLT`, `dflt`, `latn`), the default LTR
    # feature set, ascending lookup application, GSUB lookup types 1-6 and 8
    # (plus Extension type 7), lookup flags and GDEF glyph classes / mark
    # filtering sets.
    #
    # GPOS is intentionally absent: this module only answers which glyph ids a
    # run maps to.
    module GsubShaper
      DEFAULT_FEATURES = %w[
        rvrn ltra ltrm ccmp locl rlig calt clig curs dist kern liga rclt mark mkmk
      ].freeze
      EXTENSION_TYPE = 7
      REVERSE_TYPE = 8
      MAX_CONTEXT_LENGTH = 64
      MAX_NESTING = 64

      # A parsed ClassDef (format 1 or 2).
      ClassDef = Struct.new(:format, :start_glyph_id, :classes, :ranges)

      module_function

      # Shape +gids+ through the font's GSUB table with the default Latin
      # features. Returns the substituted glyph id array.
      def shape(font, gids)
        data = font.has_table?("GSUB") ? font.table_data("GSUB") : nil
        return gids.dup if data.nil? || data.empty?

        gdef = font.has_table?("GDEF") ? font.table_data("GDEF") : nil
        Shaper.new(data, gdef).shape(gids)
      end

      # The right-hand glyph ids of the subtables of the `vert` and `vrt2`
      # features (Fontspector's `vertical_glyphs`, over the GetSubstitutionMap
      # helper: single/multiple/alternate/ligature/reverse chain).
      def vertical_glyphs(font)
        data = font.has_table?("GSUB") ? font.table_data("GSUB") : nil
        verts = {}
        return verts.keys if data.nil? || data.empty?
        return verts.keys if data.bytesize < 10 || u16(data, 0) != 1

        feature_list_off = u16(data, 6).to_i
        lookup_list_off = u16(data, 8).to_i
        return verts.keys if feature_list_off.zero? || lookup_list_off.zero?

        feature_list = slice_from(data, feature_list_off)
        return verts.keys unless feature_list

        lookup_indices = []
        feature_count = u16(feature_list, 0).to_i
        feature_count.times do |i|
          raw = feature_list.byteslice(2 + (i * 6), 6)
          break unless raw && raw.bytesize == 6

          tag = raw.byteslice(0, 4)
          next unless ["vert", "vrt2"].include?(tag)

          off = raw.byteslice(4, 2).unpack1("n")
          feature = slice_from(feature_list, off)
          next unless feature

          n = u16(feature, 2).to_i
          n.times do |j|
            idx = u16(feature, 4 + (j * 2))
            lookup_indices << idx if idx
          end
        end

        lookup_list = slice_from(data, lookup_list_off)
        return verts.keys unless lookup_list

        lookup_count = u16(lookup_list, 0).to_i
        lookup_indices.uniq.each do |index|
          next if index >= lookup_count

          rec_off = u16(lookup_list, 2 + (index * 2))
          next unless rec_off

          lookup = slice_from(lookup_list, rec_off)
          next unless lookup

          lookup_type = u16(lookup, 0).to_i
          sub_count = u16(lookup, 4).to_i
          sub_count.times do |s|
            off = u16(lookup, 6 + (s * 2))
            break unless off

            raw = slice_from(lookup, off)
            next unless raw

            if lookup_type == EXTENSION_TYPE
              next unless u16(raw, 0) == 1

              ext_type = u16(raw, 2)
              ext_off = u32(raw, 4)
              next if ext_type.nil? || ext_off.nil?

              sub = slice_from(raw, ext_off)
              next unless sub

              collect_substitutions(ext_type, sub, verts)
            else
              collect_substitutions(lookup_type, raw, verts)
            end
          end
        end
        verts.keys
      end

      # ── byte readers ─────────────────────────────────────────────────────

      def u16(data, offset)
        return nil if data.nil? || offset.nil? || offset.negative?

        b = data.byteslice(offset, 2)
        b && b.bytesize == 2 ? b.unpack1("n") : nil
      end

      def i16(data, offset)
        v = u16(data, offset)
        v && (v >= 0x8000 ? v - 0x10000 : v)
      end

      def u32(data, offset)
        return nil if data.nil? || offset.nil? || offset.negative?

        b = data.byteslice(offset, 4)
        b && b.bytesize == 4 ? b.unpack1("N") : nil
      end

      def slice_from(data, offset)
        return nil if data.nil? || offset.nil? || offset.negative? || offset > data.bytesize

        data.byteslice(offset, data.bytesize - offset)
      end

      def coverage_index(cov, glyph)
        return nil if cov.nil?

        format = u16(cov, 0)
        case format
        when 1
          count = u16(cov, 2)
          return nil if count.nil?

          run = cov.byteslice(4, count * 2)
          return nil if run.nil? || run.bytesize < count * 2

          lo = 0
          hi = count
          while lo < hi
            mid = lo + ((hi - lo) / 2)
            g = run.byteslice(mid * 2, 2).unpack1("n")
            if g < glyph
              lo = mid + 1
            elsif g > glyph
              hi = mid
            else
              return mid
            end
          end
          nil
        when 2
          count = u16(cov, 2)
          return nil if count.nil?

          run = cov.byteslice(4, count * 6)
          return nil if run.nil? || run.bytesize < count * 6

          lo = 0
          hi = count
          while lo < hi
            mid = lo + ((hi - lo) / 2)
            at = mid * 6
            start_g = run.byteslice(at, 2).unpack1("n")
            end_g = run.byteslice(at + 2, 2).unpack1("n")
            if glyph < start_g
              hi = mid
            elsif glyph > end_g
              lo = mid + 1
            else
              base = run.byteslice(at + 4, 2).unpack1("n")
              return base + (glyph - start_g)
            end
          end
          nil
        end
      end

      def coverage_index_at(base, offset, glyph)
        return nil if offset.nil? || offset.zero?

        cov = slice_from(base, offset)
        coverage_index(cov, glyph)
      end

      def coverage_glyphs(cov)
        out = []
        return out if cov.nil?

        case u16(cov, 0)
        when 1
          count = u16(cov, 2).to_i
          count.times do |i|
            g = u16(cov, 4 + (i * 2))
            out << g if g
          end
        when 2
          count = u16(cov, 2).to_i
          count.times do |i|
            at = 4 + (i * 6)
            start_g = u16(cov, at)
            end_g = u16(cov, at + 2)
            break unless start_g && end_g
            next if end_g < start_g

            (start_g..end_g).each { |g| out << g }
          end
        end
        out
      end

      # nil for offset 0, ClassDef for a valid table, false for malformed.
      def class_def_at(base, offset)
        return nil if offset.nil? || offset.zero?

        data = slice_from(base, offset)
        return false unless data

        format = u16(data, 0)
        case format
        when 1
          start_gid = u16(data, 2)
          count = u16(data, 4)
          return false if start_gid.nil? || count.nil?

          classes = []
          count.times do |i|
            v = u16(data, 6 + (i * 2))
            return false if v.nil?

            classes << v
          end
          ClassDef.new(1, start_gid, classes, nil)
        when 2
          count = u16(data, 2)
          return false if count.nil?

          ranges = []
          count.times do |i|
            at = 4 + (i * 6)
            first = u16(data, at)
            last = u16(data, at + 2)
            klass = u16(data, at + 4)
            return false if first.nil? || last.nil? || klass.nil?

            ranges << [first, last, klass]
          end
          ClassDef.new(2, nil, nil, ranges)
        else
          false
        end
      end

      def class_of(class_def, glyph)
        return 0 unless class_def.is_a?(ClassDef)

        if class_def.format == 1
          return 0 if glyph < class_def.start_glyph_id

          class_def.classes[glyph - class_def.start_glyph_id] || 0
        else
          ranges = class_def.ranges
          lo = 0
          hi = ranges.length
          while lo < hi
            mid = lo + ((hi - lo) / 2)
            first = ranges[mid][0]
            if glyph < first
              hi = mid
            else
              lo = mid + 1
            end
          end
          return 0 if lo.zero?

          _first, last, klass = ranges[lo - 1]
          glyph <= last ? klass : 0
        end
      end

      def collect_substitutions(sub_type, sub, out)
        return if sub.nil? || sub.bytesize < 6

        cov_off = u16(sub, 2).to_i
        cov = slice_from(sub, cov_off)
        return unless cov

        covered = coverage_glyphs(cov)
        case sub_type
        when 1
          case u16(sub, 0)
          when 1
            delta = i16(sub, 4).to_i
            covered.each { |g| out[((g + delta) & 0xFFFF)] = true }
          when 2
            count = u16(sub, 4).to_i
            covered.each_with_index do |_g, i|
              break if i >= count

              v = u16(sub, 6 + (i * 2))
              out[v] = true if v
            end
          end
        when 2
          return unless u16(sub, 0) == 1

          seq_count = u16(sub, 4).to_i
          [seq_count, covered.length].min.times do |i|
            seq_off = u16(sub, 6 + (i * 2))
            next if seq_off.nil? || seq_off.zero?

            seq = slice_from(sub, seq_off)
            next unless seq

            n = u16(seq, 0).to_i
            n.times do |j|
              v = u16(seq, 2 + (j * 2))
              out[v] = true if v
            end
          end
        when 3
          return unless u16(sub, 0) == 1

          set_count = u16(sub, 4).to_i
          [set_count, covered.length].min.times do |i|
            set_off = u16(sub, 6 + (i * 2))
            next unless set_off

            set = slice_from(sub, set_off)
            next unless set

            n = u16(set, 0).to_i
            n.times do |j|
              v = u16(set, 2 + (j * 2))
              out[v] = true if v
            end
          end
        when 4
          return unless u16(sub, 0) == 1

          set_count = u16(sub, 4).to_i
          [set_count, covered.length].min.times do |i|
            set_off = u16(sub, 6 + (i * 2))
            next unless set_off

            set = slice_from(sub, set_off)
            next unless set

            lig_count = u16(set, 0).to_i
            lig_count.times do |j|
              lig_off = u16(set, 2 + (j * 2))
              next unless lig_off

              lig_glyph = slice_from(set, lig_off) && u16(slice_from(set, lig_off), 0)
              out[lig_glyph] = true if lig_glyph
            end
          end
        when 8
          return unless u16(sub, 0) == 1

          p = 4
          bt_count = u16(sub, p)
          return unless bt_count

          p += 2 + (bt_count * 2)
          la_count = u16(sub, p)
          return unless la_count

          p += 2 + (la_count * 2)
          sub_count = u16(sub, p).to_i
          [sub_count, covered.length].min.times do |i|
            v = u16(sub, p + 2 + (i * 2))
            out[v] = true if v
          end
        end
      end

      # The GSUB shaper state for one font.
      class Shaper
        EXTENSION_TYPE = 7
        REVERSE_TYPE = 8
        MAX_CONTEXT_LENGTH = 64
        MAX_NESTING = 64

        Lookup = Struct.new(
          :data, :lookup_type, :flag, :mark_filtering_set, :subtables,
          keyword_init: true
        )

        def initialize(data, gdef_data)
          @data = data
          @gdef = parse_gdef(gdef_data)
          @layout = parse_layout(data)
          @lookups = resolve_lookups
          @depth = 0
        end

        def shape(gids)
          @glyphs = gids.map { |id| [id, class_for(id, 0)] }
          @lookups.each { |index| apply_lookup_pass(index) }
          @glyphs.map(&:first)
        end

        private

        def u16(data, offset) = GsubShaper.u16(data, offset)

        def i16(data, offset) = GsubShaper.i16(data, offset)

        def u32(data, offset) = GsubShaper.u32(data, offset)

        def slice_from(data, offset) = GsubShaper.slice_from(data, offset)

        def coverage_index(cov, glyph) = GsubShaper.coverage_index(cov, glyph)

        def coverage_index_at(base, offset, glyph)
          GsubShaper.coverage_index_at(base, offset, glyph)
        end

        def class_of(class_def, glyph) = GsubShaper.class_of(class_def, glyph)

        # ── GDEF ─────────────────────────────────────────────────────────

        Gdef = Struct.new(:glyph_class, :mark_attach_class, :mark_sets) do
          def has_glyph_classes?
            !glyph_class.nil?
          end

          def glyph_class_of(id)
            case GsubShaper.class_of(glyph_class, id)
            when 1 then 1
            when 2 then 2
            when 3 then 3
            else 0
            end
          end

          def mark_attach_class_of(id)
            [GsubShaper.class_of(mark_attach_class, id), 255].min
          end

          def in_mark_set?(index, id)
            cov = mark_sets[index]
            !cov.nil? && !GsubShaper.coverage_index(cov, id).nil?
          end
        end

        def parse_gdef(data)
          empty = Gdef.new(nil, nil, [])
          return empty if data.nil? || data.bytesize < 4
          return empty unless u16(data, 0) == 1

          minor = u16(data, 2).to_i
          glyph_class_off = u16(data, 4).to_i
          mark_attach_off = u16(data, 10).to_i
          mark_sets_off = minor >= 2 ? u16(data, 12).to_i : 0
          glyph_class = glyph_class_off.zero? ? nil : parse_class_def(data, glyph_class_off)
          mark_attach = mark_attach_off.zero? ? nil : parse_class_def(data, mark_attach_off)
          mark_sets = mark_sets_off.zero? ? [] : parse_mark_glyph_sets(data, mark_sets_off)
          Gdef.new(glyph_class, mark_attach, mark_sets)
        end

        def parse_class_def(data, offset)
          res = GsubShaper.class_def_at(data, offset)
          res.is_a?(GsubShaper::ClassDef) ? res : nil
        end

        def parse_mark_glyph_sets(data, offset)
          table = slice_from(data, offset)
          return [] unless table
          return [] unless u16(table, 0) == 1

          count = u16(table, 2).to_i
          run = table.byteslice(4, count * 4)
          return [] unless run && run.bytesize == count * 4

          Array.new(count) do |i|
            off = run.byteslice(i * 4, 4).unpack1("N")
            slice_from(table, off)
          end
        end

        # ── layout resolution ────────────────────────────────────────────

        def parse_layout(data)
          return nil if data.bytesize < 10
          return nil unless u16(data, 0) == 1

          {
            minor_version: u16(data, 2),
            script_list_offset: u16(data, 4),
            feature_list_offset: u16(data, 6),
            lookup_list_offset: u16(data, 8),
          }
        end

        def resolve_lookups
          return [] unless @layout

          script_list = slice_from(@data, @layout[:script_list_offset].to_i)
          return [] if script_list.nil? || @layout[:script_list_offset].to_i.zero?

          selected = select_script(script_list)
          return [] unless selected

          _tag, script_offset = selected
          script = slice_from(script_list, script_offset)
          return [] unless script

          default_lang_off = u16(script, 0).to_i
          lang_off = default_lang_off.zero? ? nil : default_lang_off
          return [] unless lang_off

          lang_sys = slice_from(script, lang_off)
          return [] unless lang_sys

          required_index = u16(lang_sys, 2) || 0xFFFF
          feature_count = u16(lang_sys, 4).to_i
          feature_bytes = lang_sys.byteslice(6, feature_count * 2)
          return [] unless feature_bytes && feature_bytes.bytesize == feature_count * 2

          feature_list = slice_from(@data, @layout[:feature_list_offset].to_i)
          return [] if feature_list.nil? || @layout[:feature_list_offset].to_i.zero?

          records = read_feature_records(feature_list)
          return [] unless records

          lookup_list = slice_from(@data, @layout[:lookup_list_offset].to_i)
          lookup_count = lookup_list ? u16(lookup_list, 0).to_i : 0

          feature_lookups = lambda do |index|
            rec = records[index]
            return [] unless rec

            table = slice_from(feature_list, rec[1])
            return [] unless table

            read_feature_lookups(table).select { |l| l < lookup_count }
          end

          rvrn_lookups = []
          lookups = []
          seen_tags = []

          if required_index != 0xFFFF
            rec = records[required_index]
            if rec
              tag = rec[0]
              unless seen_tags.include?(tag)
                seen_tags << tag
                if tag == "rvrn"
                  rvrn_lookups.concat(feature_lookups.call(required_index))
                else
                  lookups.concat(feature_lookups.call(required_index))
                end
              end
            end
          end

          feature_bytes.unpack("n*").each do |index|
            rec = records[index]
            next unless rec

            tag = rec[0]
            next if seen_tags.include?(tag)

            seen_tags << tag
            next unless GsubShaper::DEFAULT_FEATURES.include?(tag)

            if tag == "rvrn"
              rvrn_lookups.concat(feature_lookups.call(index))
            else
              lookups.concat(feature_lookups.call(index))
            end
          end

          lookups = lookups.sort.uniq
          rvrn_lookups = rvrn_lookups.sort.uniq
          rvrn_lookups + lookups
        end

        def select_script(script_list)
          count = u16(script_list, 0)
          return nil if count.nil?

          run = script_list.byteslice(2, count * 6)
          return nil unless run && run.bytesize == count * 6

          records = Array.new(count) do |i|
            raw = run.byteslice(i * 6, 6)
            [raw.byteslice(0, 4), raw.byteslice(4, 2).unpack1("n")]
          end
          ["latn", "DFLT", "dflt", "latn"].each do |want|
            records.each do |tag, offset|
              return [tag, offset] if tag == want
            end
          end
          nil
        end

        def read_feature_records(feature_list)
          count = u16(feature_list, 0)
          return nil if count.nil?

          run = feature_list.byteslice(2, count * 6)
          return nil unless run && run.bytesize == count * 6

          Array.new(count) do |i|
            raw = run.byteslice(i * 6, 6)
            [raw.byteslice(0, 4), raw.byteslice(4, 2).unpack1("n")]
          end
        end

        def read_feature_lookups(feature)
          count = u16(feature, 2)
          return [] if count.nil?

          run = feature.byteslice(4, count * 2)
          return [] unless run && run.bytesize == count * 2

          run.unpack("n*")
        end

        # ── lookup application ───────────────────────────────────────────

        def parse_lookup(index)
          return nil unless @layout

          lookup_list_off = @layout[:lookup_list_offset].to_i
          return nil if lookup_list_off.zero?

          list = slice_from(@data, lookup_list_off)
          return nil unless list

          count = u16(list, 0)
          return nil if count.nil? || index >= count

          offset = u16(list, 2 + (index * 2))
          return nil if offset.nil?

          lookup = slice_from(list, offset)
          return nil unless lookup

          lookup_type = u16(lookup, 0)
          flag = u16(lookup, 2)
          sub_count = u16(lookup, 4)
          return nil if lookup_type.nil? || flag.nil? || sub_count.nil?

          sub_bytes = lookup.byteslice(6, sub_count * 2)
          return nil unless sub_bytes && sub_bytes.bytesize == sub_count * 2

          subtables = sub_bytes.unpack("n*")
          mark_filtering_set = u16(lookup, 6 + (sub_count * 2)) if (flag & 0x0010) != 0
          Lookup.new(
            data: lookup,
            lookup_type: lookup_type,
            flag: flag,
            mark_filtering_set: mark_filtering_set,
            subtables: subtables,
          )
        end

        def lookup_props(lookup)
          set = lookup.mark_filtering_set || 0
          use_set = (lookup.flag & 0x0010) != 0 && set < @gdef.mark_sets.length
          { flag: lookup.flag, mark_filtering_set: set, use_set: use_set }
        end

        def glyph_skipped?(id, klass, props)
          ignore = props[:flag] & 0x000E
          class_bit = { 1 => 0x0002, 2 => 0x0004, 3 => 0x0008 }[klass] || 0
          return true if (class_bit & ignore) != 0

          if klass == 3
            if props[:use_set]
              return !@gdef.in_mark_set?(props[:mark_filtering_set], id)
            end

            attach = (props[:flag] >> 8) & 0xFF
            return @gdef.mark_attach_class_of(id) != attach if attach != 0
          end
          false
        end

        def skippable?(idx, props)
          glyph = @glyphs[idx]
          glyph_skipped?(glyph[0], glyph[1], props)
        end

        def class_for(id, fallback)
          @gdef.has_glyph_classes? ? @gdef.glyph_class_of(id) : fallback
        end

        def replace_glyph(pos, id)
          @glyphs[pos] = [id, class_for(id, 0)]
        end

        def apply_lookup_pass(index)
          lookup = parse_lookup(index)
          return unless lookup

          props = lookup_props(lookup)
          if reverse_lookup?(lookup)
            i = @glyphs.length - 1
            while i >= 0
              unless skippable?(i, props)
                try_subtables_at(lookup, props, i)
              end
              i -= 1
            end
            return
          end
          i = 0
          while i < @glyphs.length
            if skippable?(i, props)
              i += 1
              next
            end
            result = try_subtables_at(lookup, props, i)
            i = result ? [result, @glyphs.length].min : i + 1
          end
        end

        def reverse_lookup?(lookup)
          return true if lookup.lookup_type == REVERSE_TYPE
          return false unless lookup.lookup_type == EXTENSION_TYPE

          first = lookup.subtables[0]
          return false unless first

          raw = slice_from(lookup.data, first)
          return false unless raw
          return false unless u16(raw, 0) == 1

          u16(raw, 2) == REVERSE_TYPE
        end

        def try_subtables_at(lookup, props, pos)
          lookup.subtables.each do |off|
            next if off.zero?

            raw = slice_from(lookup.data, off)
            next unless raw

            if lookup.lookup_type == EXTENSION_TYPE
              next unless u16(raw, 0) == 1

              ext_type = u16(raw, 2)
              next if ext_type.nil? || ext_type.zero? || ext_type == EXTENSION_TYPE

              ext_off = u32(raw, 4)
              next if ext_off.nil?

              sub = slice_from(raw, ext_off)
              next unless sub

              subtype = ext_type
            else
              subtype = lookup.lookup_type
              sub = raw
            end
            result = apply_gsub_subtable(subtype, sub, props, pos)
            return result if result
          end
          nil
        end

        def apply_gsub_subtable(subtype, sub, props, pos)
          case subtype
          when 1 then gsub_single(sub, pos)
          when 2 then gsub_multiple(sub, pos)
          when 3 then gsub_alternate(sub, pos)
          when 4 then gsub_ligature(sub, props, pos)
          when 5 then apply_context_subtable(sub, props, pos, false)
          when 6 then apply_context_subtable(sub, props, pos, true)
          when 8 then gsub_reverse(sub, props, pos)
          end
        end

        # GSUB 1, formats 1 and 2.
        def gsub_single(sub, pos)
          format = u16(sub, 0)
          cov_off = u16(sub, 2)
          return nil if format.nil? || cov_off.nil?

          cur = @glyphs[pos][0]
          idx = coverage_index_at(sub, cov_off, cur)
          return nil if idx.nil?

          new_id =
            case format
            when 1
              delta = i16(sub, 4)
              return nil if delta.nil?

              (cur + delta) & 0xFFFF
            when 2
              count = u16(sub, 4)
              return nil if count.nil? || idx >= count

              raw = sub.byteslice(6 + (idx * 2), 2)
              return nil unless raw && raw.bytesize == 2

              raw.unpack1("n")
            else
              return nil
            end
          replace_glyph(pos, new_id)
          pos + 1
        end

        # GSUB 2, format 1.
        def gsub_multiple(sub, pos)
          return nil unless u16(sub, 0) == 1

          cov_off = u16(sub, 2)
          seq_count = u16(sub, 4)
          return nil if cov_off.nil? || seq_count.nil?

          cur = @glyphs[pos][0]
          idx = coverage_index_at(sub, cov_off, cur)
          return nil if idx.nil? || idx >= seq_count

          seq_off = u16(sub, 6 + (idx * 2))
          return nil if seq_off.nil? || seq_off.zero?

          seq = slice_from(sub, seq_off)
          return nil unless seq

          glyph_count = u16(seq, 0)
          return nil if glyph_count.nil?

          ids_bytes = seq.byteslice(2, glyph_count * 2)
          return nil unless ids_bytes && ids_bytes.bytesize == glyph_count * 2

          ids = ids_bytes.unpack("n*")
          case glyph_count
          when 0
            @glyphs.delete_at(pos)
            pos
          when 1
            replace_glyph(pos, ids[0])
            pos + 1
          else
            orig_class = @glyphs[pos][1]
            fallback = orig_class == 2 ? 1 : 0
            replacement = ids.map { |id| [id, class_for(id, fallback)] }
            @glyphs[pos, 1] = replacement
            pos + glyph_count
          end
        end

        # GSUB 3, format 1 (first alternate).
        def gsub_alternate(sub, pos)
          return nil unless u16(sub, 0) == 1

          cov_off = u16(sub, 2)
          set_count = u16(sub, 4)
          return nil if cov_off.nil? || set_count.nil?

          cur = @glyphs[pos][0]
          idx = coverage_index_at(sub, cov_off, cur)
          return nil if idx.nil? || idx >= set_count

          set_off = u16(sub, 6 + (idx * 2))
          return nil if set_off.nil? || set_off.zero?

          set = slice_from(sub, set_off)
          return nil unless set

          count = u16(set, 0)
          return nil if count.nil? || count.zero?

          first = u16(set, 2)
          return nil if first.nil?

          replace_glyph(pos, first)
          pos + 1
        end

        # GSUB 4, format 1.
        def gsub_ligature(sub, props, pos)
          return nil unless u16(sub, 0) == 1

          cov_off = u16(sub, 2)
          set_count = u16(sub, 4)
          return nil if cov_off.nil? || set_count.nil?

          cur = @glyphs[pos][0]
          idx = coverage_index_at(sub, cov_off, cur)
          return nil if idx.nil? || idx >= set_count

          set_off = u16(sub, 6 + (idx * 2))
          return nil if set_off.nil? || set_off.zero?

          set = slice_from(sub, set_off)
          return nil unless set

          lig_count = u16(set, 0).to_i
          lig_offsets = set.byteslice(2, lig_count * 2)
          return nil unless lig_offsets && lig_offsets.bytesize == lig_count * 2

          lig_offsets.unpack("n*").each do |lig_off|
            next if lig_off.zero?

            lig = slice_from(set, lig_off)
            next unless lig

            lig_glyph = u16(lig, 0)
            comp_count = u16(lig, 2)
            next if lig_glyph.nil? || comp_count.nil?
            next if comp_count.zero? || comp_count > MAX_CONTEXT_LENGTH

            if comp_count == 1
              replace_glyph(pos, lig_glyph)
              return pos + 1
            end
            comp_bytes = lig.byteslice(4, (comp_count - 1) * 2)
            next unless comp_bytes && comp_bytes.bytesize == (comp_count - 1) * 2

            positions = [pos]
            cursor = pos
            matched = true
            comp_bytes.unpack("n*").each do |expected|
              nxt = next_matching(cursor, props, [:glyph, expected])
              if nxt.nil?
                matched = false
                break
              end
              positions << nxt
              cursor = nxt
            end
            next unless matched

            next_pos = ligate(positions, lig_glyph)
            return next_pos
          end
          nil
        end

        def ligate(positions, lig_glyph)
          match_end = positions.last + 1
          new_glyph = [lig_glyph, class_for(lig_glyph, 0)]
          positions[1..].reverse_each { |p| @glyphs.delete_at(p) }
          @glyphs[positions[0]] = new_glyph
          match_end - (positions.length - 1)
        end

        # GSUB 8, format 1.
        def gsub_reverse(sub, props, pos)
          return nil if @depth != 0

          format = u16(sub, 0)
          cov_off = u16(sub, 2)
          return nil if format != 1 || cov_off.nil?

          cur = @glyphs[pos][0]
          idx = coverage_index_at(sub, cov_off, cur)
          return nil if idx.nil?

          p = 4
          bt_count = u16(sub, p)
          return nil if bt_count.nil?

          p += 2
          bt_bytes = sub.byteslice(p, bt_count * 2)
          return nil unless bt_bytes && bt_bytes.bytesize == bt_count * 2

          p += bt_count * 2
          la_count = u16(sub, p)
          return nil if la_count.nil?

          p += 2
          la_bytes = sub.byteslice(p, la_count * 2)
          return nil unless la_bytes && la_bytes.bytesize == la_count * 2

          p += la_count * 2
          sub_count = u16(sub, p)
          return nil if sub_count.nil?

          p += 2
          sub_bytes = sub.byteslice(p, sub_count * 2)
          return nil unless sub_bytes && sub_bytes.bytesize == sub_count * 2
          return nil if idx >= sub_count

          return nil if bt_count > pos || la_count > @glyphs.length - (pos + 1)

          cursor = pos
          bt_bytes.unpack("n*").each do |off|
            cov = slice_from(sub, off)
            return nil unless cov

            found = prev_matching(cursor, props, [:coverage, cov])
            return nil if found.nil?

            cursor = found
          end
          cursor = pos
          la_bytes.unpack("n*").each do |off|
            cov = slice_from(sub, off)
            return nil unless cov

            found = next_matching(cursor, props, [:coverage, cov])
            return nil if found.nil?

            cursor = found
          end
          new_id = sub_bytes.byteslice(idx * 2, 2).unpack1("n")
          replace_glyph(pos, new_id)
          pos
        end

        # ── context application ──────────────────────────────────────────

        def matcher_matches?(matcher, glyph)
          case matcher[0]
          when :glyph then matcher[1] == glyph
          when :class then class_of(matcher[1], glyph) == matcher[2]
          when :coverage then !coverage_index(matcher[1], glyph).nil?
          else false
          end
        end

        def next_matching(from, props, matcher)
          i = from + 1
          while i < @glyphs.length
            if skippable?(i, props)
              i += 1
              next
            end
            return matcher_matches?(matcher, @glyphs[i][0]) ? i : nil
          end
          nil
        end

        def prev_matching(before, props, matcher)
          i = before
          while i.positive?
            i -= 1
            next if skippable?(i, props)

            return matcher_matches?(matcher, @glyphs[i][0]) ? i : nil
          end
          nil
        end

        def match_input_values(start, props, values)
          positions = [start]
          cursor = start
          values.each do |matcher|
            idx = next_matching(cursor, props, matcher)
            return nil if idx.nil?

            positions << idx
            cursor = idx
          end
          positions
        end

        def match_backtrack?(pos, props, values)
          cursor = pos
          values.each do |matcher|
            idx = prev_matching(cursor, props, matcher)
            return false if idx.nil?

            cursor = idx
          end
          true
        end

        def match_lookahead?(last_input, props, values)
          cursor = last_input
          values.each do |matcher|
            idx = next_matching(cursor, props, matcher)
            return false if idx.nil?

            cursor = idx
          end
          true
        end

        def apply_context_records(positions, records, match_end)
          end_pos = match_end
          count = positions.length
          records.each do |seq, lookup_index|
            next if seq >= count

            target = positions[seq]
            next if target >= @glyphs.length

            old_len = @glyphs.length
            applied = apply_nested_lookup?(lookup_index, target)
            next unless applied

            new_len = @glyphs.length
            delta = new_len - old_len
            next if delta.zero?

            end_pos = [end_pos + delta, 0].max
            if end_pos < positions[seq]
              delta += positions[seq] - end_pos
              end_pos = positions[seq]
            end
            next_idx = seq + 1
            if delta.positive?
              grow = delta
              break if count + grow > MAX_CONTEXT_LENGTH

              positions.concat(Array.new(grow, 0))
              (count - 1).downto(next_idx) do |i|
                positions[i + grow] = positions[i]
              end
              (next_idx...(next_idx + grow)).each do |j|
                positions[j] = positions[j - 1] + 1
              end
              ((next_idx + grow)...(count + grow)).each do |j|
                positions[j] += delta
              end
              count += grow
            else
              min_delta = next_idx - count
              delta = min_delta if delta < min_delta
              new_count = count + delta
              src_next = next_idx - delta
              if src_next < count && next_idx < new_count
                (0...(count - src_next)).each do |k|
                  positions[next_idx + k] = positions[src_next + k]
                end
              end
              (next_idx...new_count).each do |j|
                positions[j] += delta
              end
              positions.slice!(new_count, positions.length - new_count)
              count = new_count
            end
          end
          end_pos
        end

        def apply_nested_lookup?(index, pos)
          return false if @depth >= MAX_NESTING

          lookup = parse_lookup(index)
          return false unless lookup

          props = lookup_props(lookup)
          @depth += 1
          result = try_subtables_at(lookup, props, pos)
          @depth -= 1
          !result.nil?
        end

        def apply_context_subtable(sub, props, pos, chain)
          format = u16(sub, 0)
          return nil if format.nil?

          if chain
            case format
            when 1 then context_chain_format1(sub, props, pos)
            when 2 then context_chain_format2(sub, props, pos)
            when 3 then context_chain_format3(sub, props, pos)
            end
          else
            case format
            when 1 then context_format1(sub, props, pos)
            when 2 then context_format2(sub, props, pos)
            when 3 then context_format3(sub, props, pos)
            end
          end
        end

        def context_format1(sub, props, pos)
          cov_off = u16(sub, 2)
          set_count = u16(sub, 4)
          return nil if cov_off.nil? || set_count.nil?

          cur = @glyphs[pos][0]
          idx = coverage_index_at(sub, cov_off, cur)
          return nil if idx.nil? || idx >= set_count

          off_bytes = sub.byteslice(6 + (idx * 2), 2)
          return nil unless off_bytes && off_bytes.bytesize == 2

          set_off = off_bytes.unpack1("n")
          return nil if set_off.zero?

          rule_set = slice_from(sub, set_off)
          return nil unless rule_set

          rule_count = u16(rule_set, 0)
          return nil if rule_count.nil?

          rule_offsets = rule_set.byteslice(2, rule_count * 2)
          return nil unless rule_offsets && rule_offsets.bytesize == rule_count * 2

          rule_offsets.unpack("n*").each do |off|
            next if off.zero?

            rule = slice_from(rule_set, off)
            next unless rule

            glyph_count = u16(rule, 0)
            subst_count = u16(rule, 2)
            next if glyph_count.nil? || subst_count.nil?
            next if glyph_count.zero? || glyph_count > MAX_CONTEXT_LENGTH

            input_bytes = rule.byteslice(4, (glyph_count - 1) * 2)
            next unless input_bytes && input_bytes.bytesize == (glyph_count - 1) * 2

            records = rule.byteslice(4 + ((glyph_count - 1) * 2), subst_count * 4)
            next unless records && records.bytesize == subst_count * 4

            values = input_bytes.unpack("n*").map { |g| [:glyph, g] }
            positions = match_input_values(pos, props, values)
            next unless positions

            match_end = positions.last + 1
            recs = records.unpack("n*").each_slice(2).to_a
            return apply_context_records(positions, recs, match_end)
          end
          nil
        end

        def context_format2(sub, props, pos)
          cov_off = u16(sub, 2)
          class_def_off = u16(sub, 4)
          set_count = u16(sub, 6)
          return nil if cov_off.nil? || class_def_off.nil? || set_count.nil?

          cur = @glyphs[pos][0]
          return nil if coverage_index_at(sub, cov_off, cur).nil?

          class_def = GsubShaper.class_def_at(sub, class_def_off)
          return nil if class_def == false

          klass = class_of(class_def, cur)
          return nil if klass >= set_count

          off_bytes = sub.byteslice(8 + (klass * 2), 2)
          return nil unless off_bytes && off_bytes.bytesize == 2

          set_off = off_bytes.unpack1("n")
          return nil if set_off.zero?

          rule_set = slice_from(sub, set_off)
          return nil unless rule_set

          rule_count = u16(rule_set, 0)
          return nil if rule_count.nil?

          rule_offsets = rule_set.byteslice(2, rule_count * 2)
          return nil unless rule_offsets && rule_offsets.bytesize == rule_count * 2

          rule_offsets.unpack("n*").each do |off|
            next if off.zero?

            rule = slice_from(rule_set, off)
            next unless rule

            glyph_count = u16(rule, 0)
            subst_count = u16(rule, 2)
            next if glyph_count.nil? || subst_count.nil?
            next if glyph_count.zero? || glyph_count > MAX_CONTEXT_LENGTH

            input_bytes = rule.byteslice(4, (glyph_count - 1) * 2)
            next unless input_bytes && input_bytes.bytesize == (glyph_count - 1) * 2

            records = rule.byteslice(4 + ((glyph_count - 1) * 2), subst_count * 4)
            next unless records && records.bytesize == subst_count * 4

            values = input_bytes.unpack("n*").map { |k| [:class, class_def, k] }
            positions = match_input_values(pos, props, values)
            next unless positions

            match_end = positions.last + 1
            recs = records.unpack("n*").each_slice(2).to_a
            return apply_context_records(positions, recs, match_end)
          end
          nil
        end

        def context_format3(sub, props, pos)
          glyph_count = u16(sub, 2)
          subst_count = u16(sub, 4)
          return nil if glyph_count.nil? || subst_count.nil?
          return nil if glyph_count.zero? || glyph_count > MAX_CONTEXT_LENGTH

          cov_offsets = sub.byteslice(6, glyph_count * 2)
          return nil unless cov_offsets && cov_offsets.bytesize == glyph_count * 2

          cur = @glyphs[pos][0]
          offsets = cov_offsets.unpack("n*")
          return nil if coverage_index_at(sub, offsets[0], cur).nil?

          values = []
          offsets[1..].each do |off|
            cov = slice_from(sub, off)
            return nil unless cov

            values << [:coverage, cov]
          end
          records_off = 6 + (glyph_count * 2)
          records = sub.byteslice(records_off, subst_count * 4)
          return nil unless records && records.bytesize == subst_count * 4

          positions = match_input_values(pos, props, values)
          return nil unless positions

          match_end = positions.last + 1
          recs = records.unpack("n*").each_slice(2).to_a
          apply_context_records(positions, recs, match_end)
        end

        def context_chain_format1(sub, props, pos)
          cov_off = u16(sub, 2)
          set_count = u16(sub, 4)
          return nil if cov_off.nil? || set_count.nil?

          cur = @glyphs[pos][0]
          idx = coverage_index_at(sub, cov_off, cur)
          return nil if idx.nil? || idx >= set_count

          off_bytes = sub.byteslice(6 + (idx * 2), 2)
          return nil unless off_bytes && off_bytes.bytesize == 2

          set_off = off_bytes.unpack1("n")
          return nil if set_off.zero?

          rule_set = slice_from(sub, set_off)
          return nil unless rule_set

          rule_count = u16(rule_set, 0)
          return nil if rule_count.nil?

          rule_offsets = rule_set.byteslice(2, rule_count * 2)
          return nil unless rule_offsets && rule_offsets.bytesize == rule_count * 2

          rule_offsets.unpack("n*").each do |off|
            next if off.zero?

            rule = slice_from(rule_set, off)
            next unless rule

            parsed = parse_chain_rule(rule, :glyph)
            next unless parsed

            end_pos = apply_chain_rule(props, pos, parsed)
            return end_pos if end_pos
          end
          nil
        end

        def context_chain_format2(sub, props, pos)
          cov_off = u16(sub, 2)
          bt_cd = u16(sub, 4)
          in_cd = u16(sub, 6)
          la_cd = u16(sub, 8)
          set_count = u16(sub, 10)
          if cov_off.nil? || bt_cd.nil? || in_cd.nil? || la_cd.nil? || set_count.nil?
            return nil
          end

          cur = @glyphs[pos][0]
          return nil if coverage_index_at(sub, cov_off, cur).nil?

          bt_def = GsubShaper.class_def_at(sub, bt_cd)
          in_def = GsubShaper.class_def_at(sub, in_cd)
          la_def = GsubShaper.class_def_at(sub, la_cd)
          return nil if bt_def == false || in_def == false || la_def == false

          klass = class_of(in_def, cur)
          return nil if klass >= set_count

          off_bytes = sub.byteslice(12 + (klass * 2), 2)
          return nil unless off_bytes && off_bytes.bytesize == 2

          set_off = off_bytes.unpack1("n")
          return nil if set_off.zero?

          rule_set = slice_from(sub, set_off)
          return nil unless rule_set

          rule_count = u16(rule_set, 0)
          return nil if rule_count.nil?

          rule_offsets = rule_set.byteslice(2, rule_count * 2)
          return nil unless rule_offsets && rule_offsets.bytesize == rule_count * 2

          rule_offsets.unpack("n*").each do |off|
            next if off.zero?

            rule = slice_from(rule_set, off)
            next unless rule

            parsed = parse_chain_rule(rule, [:class, bt_def, in_def, la_def])
            next unless parsed

            end_pos = apply_chain_rule(props, pos, parsed)
            return end_pos if end_pos
          end
          nil
        end

        def context_chain_format3(sub, props, pos)
          p = 2
          bt_count = u16(sub, p)
          return nil if bt_count.nil?

          p += 2
          bt_bytes = sub.byteslice(p, bt_count * 2)
          return nil unless bt_bytes && bt_bytes.bytesize == bt_count * 2

          p += bt_count * 2
          in_count = u16(sub, p)
          return nil if in_count.nil?

          p += 2
          return nil if in_count.zero? || in_count > MAX_CONTEXT_LENGTH

          in_bytes = sub.byteslice(p, in_count * 2)
          return nil unless in_bytes && in_bytes.bytesize == in_count * 2

          p += in_count * 2
          la_count = u16(sub, p)
          return nil if la_count.nil?

          p += 2
          la_bytes = sub.byteslice(p, la_count * 2)
          return nil unless la_bytes && la_bytes.bytesize == la_count * 2

          p += la_count * 2
          record_count = u16(sub, p)
          return nil if record_count.nil?

          p += 2
          records = sub.byteslice(p, record_count * 4)
          return nil unless records && records.bytesize == record_count * 4

          cur = @glyphs[pos][0]
          in_offsets = in_bytes.unpack("n*")
          return nil if coverage_index_at(sub, in_offsets[0], cur).nil?

          input_values = []
          in_offsets[1..].each do |off|
            cov = slice_from(sub, off)
            return nil unless cov

            input_values << [:coverage, cov]
          end

          backtrack_values = bt_bytes.unpack("n*").map do |off|
            cov = slice_from(sub, off)
            return nil unless cov

            [:coverage, cov]
          end
          lookahead_values = la_bytes.unpack("n*").map do |off|
            cov = slice_from(sub, off)
            return nil unless cov

            [:coverage, cov]
          end

          positions = match_input_values(pos, props, input_values)
          return nil unless positions

          match_end = positions.last + 1
          return nil unless match_lookahead?(match_end - 1, props, lookahead_values)
          return nil unless match_backtrack?(pos, props, backtrack_values)

          recs = records.unpack("n*").each_slice(2).to_a
          apply_context_records(positions, recs, match_end)
        end

        def parse_chain_rule(rule, kind)
          p = 0
          bt_count = u16(rule, p)
          return nil if bt_count.nil?

          p += 2
          bt_bytes = rule.byteslice(p, bt_count * 2)
          return nil unless bt_bytes && bt_bytes.bytesize == bt_count * 2

          p += bt_count * 2
          in_count = u16(rule, p)
          return nil if in_count.nil?

          p += 2
          return nil if in_count.zero? || in_count > MAX_CONTEXT_LENGTH

          in_len = in_count - 1
          in_bytes = rule.byteslice(p, in_len * 2)
          return nil unless in_bytes && in_bytes.bytesize == in_len * 2

          p += in_len * 2
          la_count = u16(rule, p)
          return nil if la_count.nil?

          p += 2
          la_bytes = rule.byteslice(p, la_count * 2)
          return nil unless la_bytes && la_bytes.bytesize == la_count * 2

          p += la_count * 2
          subst_count = u16(rule, p)
          return nil if subst_count.nil?

          p += 2
          records = rule.byteslice(p, subst_count * 4)
          return nil unless records && records.bytesize == subst_count * 4

          map = lambda do |bytes, which|
            bytes.unpack("n*").map do |value|
              if kind == :glyph
                [:glyph, value]
              else
                cd = kind[1 + which]
                [:class, cd, value]
              end
            end
          end
          {
            backtrack: map.call(bt_bytes, 0),
            input: map.call(in_bytes, 1),
            lookahead: map.call(la_bytes, 2),
            records: records.unpack("n*").each_slice(2).to_a,
          }
        end

        def apply_chain_rule(props, pos, rule)
          positions = match_input_values(pos, props, rule[:input])
          return nil unless positions

          match_end = positions.last + 1
          return nil unless match_lookahead?(match_end - 1, props, rule[:lookahead])
          return nil unless match_backtrack?(pos, props, rule[:backtrack])

          apply_context_records(positions, rule[:records], match_end)
        end
      end
    end
  end
end
