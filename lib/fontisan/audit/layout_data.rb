# frozen_string_literal: true

module Fontisan
  module Audit
    # Minimal raw-byte readers of the GSUB/GPOS tables shared by the wave 19
    # Fontspector checks: GSUB substitution maps (left-hand and right-hand
    # glyphs per subtable), script tags and GPOS mark-to-base coverages.
    #
    # Every read is bounds-checked; malformed data reads as absent.
    module LayoutData
      # Lookup types that carry a substitution map (read-fonts'
      # SubstitutionSubtables): Single, Multiple, Alternate, Ligature and
      # ReverseChainSingle. Contextual lookups (5, 6) map to an empty list.
      EXTENSION_GSUB_TYPE = 7
      EXTENSION_GPOS_TYPE = 9
      GSUB_SUBSTITUTION_TYPES = [1, 2, 3, 4, 8].freeze
      MARK_BASE_TYPE = 4

      module_function

      # ── Byte readers ───────────────────────────────────────────────────

      def u8(data, off)
        return nil if off.nil? || off.negative? || off >= data.bytesize

        data.getbyte(off)
      end

      def u16(data, off)
        return nil if off.nil? || off.negative? || off + 2 > data.bytesize

        data.byteslice(off, 2).unpack1("n")
      end

      def i16(data, off)
        v = u16(data, off)
        v && v >= 0x8000 ? v - 0x10000 : v
      end

      def u32(data, off)
        return nil if off.nil? || off.negative? || off + 4 > data.bytesize

        data.byteslice(off, 4).unpack1("N")
      end

      def tag(data, off)
        return nil if off.nil? || off.negative? || off + 4 > data.bytesize

        data.byteslice(off, 4)
      end

      def table_data(font, tag)
        return nil unless font.has_table?(tag)

        font.table_data(tag)
      rescue StandardError
        nil
      end

      # ── Coverage ───────────────────────────────────────────────────────

      # Glyph ids of the Coverage table at +off+ (in coverage-index order),
      # or nil when malformed.
      def coverage_glyphs(data, off)
        return nil if off.nil? || off.negative? || off + 4 > data.bytesize

        format = u16(data, off)
        case format
        when 1
          count = u16(data, off + 2)
          return nil if count.nil? || off + 4 + count * 2 > data.bytesize

          data.byteslice(off + 4, count * 2).unpack("n*")
        when 2
          count = u16(data, off + 2)
          return nil if count.nil? || off + 4 + count * 6 > data.bytesize

          out = []
          count.times do |i|
            first = u16(data, off + 4 + i * 6)
            last = u16(data, off + 6 + i * 6)
            next if first.nil? || last.nil? || first > last

            (first..last).each { |g| out << g }
          end
          out
        end
      end

      # ── GSUB ───────────────────────────────────────────────────────────

      # Every (lhs glyphs, rhs glyphs) pair of the GSUB table, across all
      # lookups and subtables in lookup order.
      def substitutions(font)
        data = table_data(font, "GSUB")
        return [] unless data

        lookup_offsets(data).flat_map do |lookup_off|
          substitutions_for_lookup(data, lookup_off)
        end
      end

      # LHS glyph ids removed by the lookups at +indices+ (used by
      # missing_small_caps_glyphs).
      def lhs_glyphs(font, indices)
        data = table_data(font, "GSUB")
        return [] unless data

        offsets = lookup_offsets(data)
        result = []
        indices.each do |index|
          lookup_off = offsets[index.to_i]
          next unless lookup_off

          result.concat(lhs_glyphs_for_lookup(data, lookup_off))
        end
        result
      end

      # Lookup indices of every FeatureRecord tagged +wanted+ (in record
      # order, duplicates kept).
      def feature_lookup_indices(font, wanted)
        data = table_data(font, "GSUB")
        return [] unless data

        feature_list = u16(data, 6)
        return [] if feature_list.nil? || feature_list.zero?

        base = feature_list
        count = u16(data, base)
        return [] if count.nil? || base + 2 + count * 6 > data.bytesize

        out = []
        count.times do |i|
          rec = base + 2 + i * 6
          next unless tag(data, rec) == wanted

          feat_off = u16(data, rec + 4)
          next unless feat_off

          feat = base + feat_off
          lookup_count = u16(data, feat + 2)
          next if lookup_count.nil? || feat + 4 + lookup_count * 2 > data.bytesize

          out.concat(data.byteslice(feat + 4, lookup_count * 2).unpack("n*"))
        end
        out
      end

      # Lookup offsets (relative to the LookupList) for the GSUB table.
      def lookup_offsets(data)
        lookup_list = u16(data, 8)
        return [] if lookup_list.nil? || lookup_list.zero?

        count = u16(data, lookup_list)
        return [] if count.nil? || lookup_list + 2 + count * 2 > data.bytesize

        data.byteslice(lookup_list + 2, count * 2).unpack("n*").map do |off|
          lookup_list + off
        end
      end

      # Subtable starts of one lookup: [lookup_type, subtable_offset, base]
      # with extension subtables resolved. +base+ is the offset the subtable
      # offsets are relative to (the lookup start; for an extension the
      # extension subtable start).
      def lookup_subtables(data, lookup_off)
        lookup_type = u16(data, lookup_off)
        subtable_count = u16(data, lookup_off + 4)
        return [] if lookup_type.nil? || subtable_count.nil?
        return [] if lookup_off + 6 + subtable_count * 2 > data.bytesize

        offsets = data.byteslice(lookup_off + 6, subtable_count * 2).unpack("n*")
        out = []
        offsets.each do |sub_off|
          sub = lookup_off + sub_off
          if [EXTENSION_GSUB_TYPE, EXTENSION_GPOS_TYPE].include?(lookup_type)
            ext_type = u16(data, sub + 2)
            ext_offset = u32(data, sub + 4)
            next if ext_type.nil? || ext_offset.nil?

            out << [ext_type, sub + ext_offset]
          else
            out << [lookup_type, sub]
          end
        end
        out
      end

      def substitutions_for_lookup(data, lookup_off)
        lookup_subtables(data, lookup_off).flat_map do |type, sub|
          next [] unless GSUB_SUBSTITUTION_TYPES.include?(type)

          substitutions_for_subtable(data, type, sub)
        end
      end

      def lhs_glyphs_for_lookup(data, lookup_off)
        lookup_subtables(data, lookup_off).flat_map do |type, sub|
          next [] unless GSUB_SUBSTITUTION_TYPES.include?(type)

          lhs_glyphs_for_subtable(data, type, sub)
        end
      end

      def lhs_glyphs_for_subtable(data, type, sub)
        cov_off = u16(data, sub + 2)
        return [] unless cov_off

        coverage_glyphs(data, sub + cov_off) || []
      end

      # [[lhs, rhs], ...] of one GSUB subtable.
      def substitutions_for_subtable(data, type, sub)
        case type
        when 1 then single_substitutions(data, sub)
        when 2 then multiple_substitutions(data, sub)
        when 3 then alternate_substitutions(data, sub)
        when 4 then ligature_substitutions(data, sub)
        when 8 then reverse_substitutions(data, sub)
        else []
        end
      end

      def single_substitutions(data, sub)
        format = u16(data, sub)
        cov_off = u16(data, sub + 2)
        return [] unless cov_off

        coverage = coverage_glyphs(data, sub + cov_off)
        return [] unless coverage

        if format == 1
          delta = i16(data, sub + 4)
          return [] if delta.nil?

          coverage.map do |gid|
            new_gid = (gid + delta) & 0xFFFF
            [[gid], [new_gid]]
          end
        elsif format == 2
          count = u16(data, sub + 4)
          return [] if count.nil? || sub + 6 + count * 2 > data.bytesize

          subs = data.byteslice(sub + 6, count * 2).unpack("n*")
          coverage.zip(subs).filter_map do |gid, new_gid|
            new_gid ? [[gid], [new_gid]] : nil
          end
        else
          []
        end
      end

      def multiple_substitutions(data, sub)
        return [] unless u16(data, sub) == 1

        cov_off = u16(data, sub + 2)
        count = u16(data, sub + 4)
        return [] if cov_off.nil? || count.nil?
        return [] if sub + 6 + count * 2 > data.bytesize

        coverage = coverage_glyphs(data, sub + cov_off)
        return [] unless coverage

        offsets = data.byteslice(sub + 6, count * 2).unpack("n*")
        coverage.zip(offsets).filter_map do |gid, seq_off|
          next nil unless seq_off

          seq = sub + seq_off
          n = u16(data, seq)
          next nil if n.nil? || seq + 2 + n * 2 > data.bytesize

          rhs = data.byteslice(seq + 2, n * 2).unpack("n*")
          [[gid], rhs]
        end
      end

      def alternate_substitutions(data, sub)
        return [] unless u16(data, sub) == 1

        cov_off = u16(data, sub + 2)
        count = u16(data, sub + 4)
        return [] if cov_off.nil? || count.nil?
        return [] if sub + 6 + count * 2 > data.bytesize

        coverage = coverage_glyphs(data, sub + cov_off)
        return [] unless coverage

        offsets = data.byteslice(sub + 6, count * 2).unpack("n*")
        coverage.zip(offsets).filter_map do |gid, set_off|
          next nil unless set_off

          set = sub + set_off
          n = u16(data, set)
          next nil if n.nil? || set + 2 + n * 2 > data.bytesize

          rhs = data.byteslice(set + 2, n * 2).unpack("n*")
          [[gid], rhs]
        end
      end

      def ligature_substitutions(data, sub)
        return [] unless u16(data, sub) == 1

        cov_off = u16(data, sub + 2)
        count = u16(data, sub + 4)
        return [] if cov_off.nil? || count.nil?
        return [] if sub + 6 + count * 2 > data.bytesize

        coverage = coverage_glyphs(data, sub + cov_off)
        return [] unless coverage

        offsets = data.byteslice(sub + 6, count * 2).unpack("n*")
        out = []
        coverage.zip(offsets).each do |first_gid, set_off|
          next unless set_off

          set = sub + set_off
          lig_count = u16(data, set)
          next if lig_count.nil? || set + 2 + lig_count * 2 > data.bytesize

          data.byteslice(set + 2, lig_count * 2).unpack("n*").each do |lig_off|
            lig = set + lig_off
            lig_glyph = u16(data, lig)
            comp_count = u16(data, lig + 2)
            next if lig_glyph.nil? || comp_count.nil?

            lhs = [first_gid]
            if comp_count > 1
              comps = data.byteslice(lig + 4, (comp_count - 1) * 2)
              lhs.concat(comps.unpack("n*")) if comps
            end
            out << [lhs, [lig_glyph]]
          end
        end
        out
      end

      def reverse_substitutions(data, sub)
        return [] unless u16(data, sub) == 1

        cov_off = u16(data, sub + 2)
        return [] unless cov_off

        pos = sub + 4
        backtrack_count = u16(data, pos)
        return [] if backtrack_count.nil?

        pos += 2 + backtrack_count * 2
        lookahead_count = u16(data, pos)
        return [] if lookahead_count.nil?

        pos += 2 + lookahead_count * 2
        glyph_count = u16(data, pos)
        return [] if glyph_count.nil? || pos + 2 + glyph_count * 2 > data.bytesize

        subs = data.byteslice(pos + 2, glyph_count * 2).unpack("n*")
        coverage = coverage_glyphs(data, sub + cov_off)
        return [] unless coverage

        coverage.zip(subs).filter_map do |gid, new_gid|
          new_gid ? [[gid], [new_gid]] : nil
        end
      end

      # ── GPOS ───────────────────────────────────────────────────────────

      # Script tags of a layout table's ScriptList (GSUB or GPOS), as
      # 4-byte strings; [] when absent or malformed.
      def script_tags(font, table_tag)
        data = table_data(font, table_tag)
        return [] unless data

        offset = u16(data, 4)
        return [] if offset.nil? || offset.zero?

        count = u16(data, offset)
        return [] if count.nil? || offset + 2 + count * 6 > data.bytesize

        Array.new(count) do |i|
          tag(data, offset + 2 + i * 6)
        end.compact
      end

      # MarkToBase attachments: [does_attach(Set of mark gids),
      # attachments(Hash base_gid => Set of mark gids)]. Every mark in a
      # subtable's mark coverage is treated as attaching to every base in the
      # base coverage, matching Fontspector's find_all_attachments.
      def mark_base_attachments(font)
        data = table_data(font, "GPOS")
        does_attach = {}
        attachments = Hash.new { |h, k| h[k] = {} }
        return [does_attach, attachments] unless data

        lookup_list = u16(data, 8)
        return [does_attach, attachments] if lookup_list.nil? || lookup_list.zero?

        count = u16(data, lookup_list)
        return [does_attach, attachments] if count.nil?

        offsets = data.byteslice(lookup_list + 2, count * 2)
        return [does_attach, attachments] unless offsets && offsets.bytesize == count * 2

        offsets.unpack("n*").each do |off|
          lookup_off = lookup_list + off
          lookup_subtables(data, lookup_off).each do |type, sub|
            next unless type == MARK_BASE_TYPE

            collect_mark_base(data, sub, does_attach, attachments)
          end
        end
        [does_attach, attachments]
      end

      def collect_mark_base(data, sub, does_attach, attachments)
        format = u16(data, sub)
        return unless [1, 2].include?(format)

        mark_cov_off = u16(data, sub + 2)
        base_cov_off = u16(data, sub + 4)
        return if mark_cov_off.nil? || base_cov_off.nil?

        marks = coverage_glyphs(data, sub + mark_cov_off)
        bases = coverage_glyphs(data, sub + base_cov_off)
        return if marks.nil? || bases.nil?

        marks.each { |m| does_attach[m] = true }
        bases.each do |base|
          marks.each { |mark| attachments[base][mark] = true }
        end
      end
    end
  end
end
