# frozen_string_literal: true

module Fontisan
  module Subset
    # Structural validator for OpenType layout tables (GSUB, GPOS, GDEF,
    # and the GPOS-style lookups embedded in JSTF). It re-parses the table
    # and verifies that every glyph ID referenced by Coverage / ClassDef /
    # substitution / positioning records is below the subset glyph count,
    # and that lookup indices and offsets stay in bounds.
    module LayoutValidator
      class Reader
        attr_reader :data, :tag

        def initialize(data, tag)
          @data = data
          @tag = tag
        end

        def fail!(message)
          raise Fontisan::SubsettingError, "#{@tag}: #{message}"
        end

        def need(off, len)
          if off.negative? || len.negative? || off + len > @data.bytesize
            fail!("range [#{off}, #{off + len}) outside table size #{@data.bytesize}")
          end
        end

        def u8(off)
          need(off, 1)
          @data.getbyte(off)
        end

        def u16(off)
          need(off, 2)
          @data.byteslice(off, 2).unpack1("n")
        end

        def i16(off)
          v = u16(off)
          v >= 0x8000 ? v - 0x10000 : v
        end

        def u32(off)
          need(off, 4)
          @data.byteslice(off, 4).unpack1("N")
        end

        def bytes(off, len)
          need(off, len)
          @data.byteslice(off, len)
        end
      end

      module_function

      def validate_gsub(data, num_glyphs, tag: "GSUB")
        validate_layout(data, num_glyphs, false, tag)
      end

      def validate_gpos(data, num_glyphs, tag: "GPOS")
        validate_layout(data, num_glyphs, true, tag)
      end

      def validate_gpos_lookup(data, num_glyphs, tag: "JSTF")
        r = Reader.new(data, tag)
        validate_lookup(r, 0, num_glyphs, true, nil, 0)
      end

      # ---------- top-level tables ----------

      def validate_layout(data, num_glyphs, gpos, tag)
        r = Reader.new(data, tag)
        r.need(0, 10)
        major = r.u16(0)
        minor = r.u16(2)
        unless major == 1 && [0, 1].include?(minor)
          r.fail!("unsupported layout version #{major}.#{minor}")
        end
        header_len = minor >= 1 ? 14 : 10
        r.need(0, header_len)
        script_off = r.u16(4)
        feature_off = r.u16(6)
        lookup_off = r.u16(8)
        feature_var_off = minor >= 1 ? r.u32(10) : 0

        lookup_count = validate_lookup_list(r, lookup_off, num_glyphs, gpos)
        validate_feature_list(r, feature_off, lookup_count) if feature_off.positive?
        validate_script_list(r, script_off) if script_off.positive?
        r.need(feature_var_off, 8) if feature_var_off.positive?
      end

      def validate_script_list(r, abs)
        r.need(abs, 2)
        count = r.u16(abs)
        r.need(abs, 2 + (count * 6))
        count.times do |i|
          rec = abs + 2 + (i * 6)
          off = r.u16(rec + 4)
          script = abs + off
          r.need(script, 4)
          default_off = r.u16(script)
          lang_count = r.u16(script + 2)
          r.need(script, 4 + (lang_count * 6))
          validate_langsys(r, script + default_off) if default_off.positive?
          lang_count.times do |j|
            rec2 = script + 4 + (j * 6)
            loff = r.u16(rec2 + 4)
            validate_langsys(r, script + loff) if loff.positive?
          end
        end
      end

      def validate_langsys(r, abs)
        r.need(abs, 6)
        count = r.u16(abs + 4)
        r.need(abs, 6 + (count * 2))
      end

      def validate_feature_list(r, abs, lookup_count)
        return 0 if abs.zero?

        r.need(abs, 2)
        count = r.u16(abs)
        r.need(abs, 2 + (count * 6))
        count.times do |i|
          rec = abs + 2 + (i * 6)
          off = r.u16(rec + 4)
          feature = abs + off
          r.need(feature, 4)
          lookup_total = r.u16(feature + 2)
          r.need(feature, 4 + (lookup_total * 2))
          lookup_total.times do |j|
            index = r.u16(feature + 4 + (j * 2))
            if index >= lookup_count
              r.fail!("feature lookup index #{index} >= lookupCount #{lookup_count}")
            end
          end
        end
        count
      end

      def validate_lookup_list(r, abs, num_glyphs, gpos)
        r.need(abs, 2)
        count = r.u16(abs)
        r.need(abs, 2 + (count * 2))
        count.times do |i|
          off = r.u16(abs + 2 + (i * 2))
          validate_lookup(r, abs + off, num_glyphs, gpos, count, 0)
        end
        count
      end

      def validate_lookup(r, abs, num_glyphs, gpos, lookup_count, depth)
        r.fail!("lookup nesting too deep") if depth > 4
        r.need(abs, 6)
        lookup_type = r.u16(abs)
        flag = r.u16(abs + 2)
        sub_count = r.u16(abs + 4)
        header_size = 6 + (sub_count * 2) + ((flag & 0x0010).zero? ? 0 : 2)
        r.need(abs, header_size)
        sub_count.times do |i|
          off = r.u16(abs + 6 + (i * 2))
          sub_abs = abs + off
          validate_subtable(r, sub_abs, lookup_type, num_glyphs, gpos,
                            lookup_count, depth, abs)
        end
      end

      def validate_subtable(r, abs, lookup_type, num_glyphs, gpos, lookup_count,
                            depth, lookup_abs)
        ext_type = gpos ? 9 : 7
        if lookup_type == ext_type
          r.need(abs, 8)
          r.fail!("extension subtable format must be 1") unless r.u16(abs) == 1
          inner_type = r.u16(abs + 2)
          inner_off = r.u32(abs + 4)
          validate_subtable(r, abs + inner_off, inner_type, num_glyphs, gpos,
                            lookup_count, depth + 1, lookup_abs)
          return
        end

        if gpos
          validate_gpos_subtable(r, abs, lookup_type, num_glyphs, lookup_count)
        else
          validate_gsub_subtable(r, abs, lookup_type, num_glyphs, lookup_count)
        end
      end

      # ---------- GSUB subtables ----------

      def validate_gsub_subtable(r, abs, type, num, lookup_count)
        case type
        when 1 then validate_single_subst(r, abs, num)
        when 2 then validate_multiple_subst(r, abs, num)
        when 3 then validate_alternate_subst(r, abs, num)
        when 4 then validate_ligature_subst(r, abs, num)
        when 5 then validate_context(r, abs, num, lookup_count)
        when 6 then validate_chain_context(r, abs, num, lookup_count)
        when 8 then validate_reverse_chain(r, abs, num)
        else
          r.fail!("unsupported GSUB lookup type #{type}")
        end
      end

      def validate_single_subst(r, abs, num)
        r.need(abs, 6)
        fmt = r.u16(abs)
        cov_off = r.u16(abs + 2)
        glyphs = read_coverage(r, abs + cov_off, num)
        case fmt
        when 1
          delta = r.i16(abs + 4)
          glyphs.each do |gid|
            mapped = (gid + delta) & 0xFFFF
            r.fail!("substitute glyph #{mapped} >= numGlyphs") if mapped >= num
          end
        when 2
          count = r.u16(abs + 4)
          r.need(abs, 6 + (count * 2))
          r.fail!("coverage count mismatch") unless glyphs.size == count
          count.times do |i|
            gid = r.u16(abs + 6 + (i * 2))
            r.fail!("substitute glyph #{gid} >= numGlyphs") if gid >= num
          end
        else
          r.fail!("unsupported SingleSubst format #{fmt}")
        end
      end

      def validate_multiple_subst(r, abs, num)
        r.need(abs, 6)
        r.fail!("MultipleSubst format must be 1") unless r.u16(abs) == 1
        cov = read_coverage(r, abs + r.u16(abs + 2), num)
        count = r.u16(abs + 4)
        r.need(abs, 6 + (count * 2))
        r.fail!("coverage count mismatch") unless cov.size == count
        count.times do |i|
          seq = abs + r.u16(abs + 6 + (i * 2))
          r.need(seq, 2)
          glyph_count = r.u16(seq)
          r.need(seq, 2 + (glyph_count * 2))
          glyph_count.times do |j|
            gid = r.u16(seq + 2 + (j * 2))
            r.fail!("substitute glyph #{gid} >= numGlyphs") if gid >= num
          end
        end
      end

      def validate_alternate_subst(r, abs, num)
        r.need(abs, 6)
        r.fail!("AlternateSubst format must be 1") unless r.u16(abs) == 1
        cov = read_coverage(r, abs + r.u16(abs + 2), num)
        count = r.u16(abs + 4)
        r.need(abs, 6 + (count * 2))
        r.fail!("coverage count mismatch") unless cov.size == count
        count.times do |i|
          set = abs + r.u16(abs + 6 + (i * 2))
          r.need(set, 2)
          glyph_count = r.u16(set)
          r.need(set, 2 + (glyph_count * 2))
          glyph_count.times do |j|
            gid = r.u16(set + 2 + (j * 2))
            r.fail!("alternate glyph #{gid} >= numGlyphs") if gid >= num
          end
        end
      end

      def validate_ligature_subst(r, abs, num)
        r.need(abs, 6)
        r.fail!("LigatureSubst format must be 1") unless r.u16(abs) == 1
        cov = read_coverage(r, abs + r.u16(abs + 2), num)
        count = r.u16(abs + 4)
        r.need(abs, 6 + (count * 2))
        r.fail!("coverage count mismatch") unless cov.size == count
        count.times do |i|
          set = abs + r.u16(abs + 6 + (i * 2))
          r.need(set, 2)
          lig_count = r.u16(set)
          r.need(set, 2 + (lig_count * 2))
          lig_count.times do |j|
            lig = set + r.u16(set + 2 + (j * 2))
            r.need(lig, 4)
            glyph = r.u16(lig)
            r.fail!("ligature glyph #{glyph} >= numGlyphs") if glyph >= num
            comp_count = r.u16(lig + 2)
            r.fail!("ligature has no components") if comp_count.zero?
            r.need(lig, 4 + ((comp_count - 1) * 2))
            (comp_count - 1).times do |k|
              gid = r.u16(lig + 4 + (k * 2))
              r.fail!("ligature component #{gid} >= numGlyphs") if gid >= num
            end
          end
        end
      end

      def validate_reverse_chain(r, abs, num)
        r.need(abs, 8)
        r.fail!("ReverseChainSingleSubst format must be 1") unless r.u16(abs) == 1
        cov = read_coverage(r, abs + r.u16(abs + 2), num)
        pos = abs + 4
        back_count = r.u16(pos)
        pos += 2
        r.need(pos, back_count * 2)
        back_count.times do |i|
          read_coverage(r, abs + r.u16(pos + (i * 2)), num)
        end
        pos += back_count * 2
        look_count = r.u16(pos)
        pos += 2
        r.need(pos, look_count * 2)
        look_count.times do |i|
          read_coverage(r, abs + r.u16(pos + (i * 2)), num)
        end
        pos += look_count * 2
        glyph_count = r.u16(pos)
        pos += 2
        r.need(pos, glyph_count * 2)
        r.fail!("coverage count mismatch") unless cov.size == glyph_count
        glyph_count.times do |i|
          gid = r.u16(pos + (i * 2))
          r.fail!("substitute glyph #{gid} >= numGlyphs") if gid >= num
        end
      end

      # ---------- contextual GSUB / GPOS ----------

      def validate_context(r, abs, num, lookup_count)
        r.need(abs, 6)
        fmt = r.u16(abs)
        case fmt
        when 1
          cov = read_coverage(r, abs + r.u16(abs + 2), num)
          set_count = r.u16(abs + 4)
          r.need(abs, 6 + (set_count * 2))
          r.fail!("coverage count mismatch") unless cov.size == set_count
          set_count.times do |i|
            off = r.u16(abs + 6 + (i * 2))
            next if off.zero?

            set = abs + off
            r.need(set, 2)
            rule_count = r.u16(set)
            r.need(set, 2 + (rule_count * 2))
            rule_count.times do |j|
              rule = set + r.u16(set + 2 + (j * 2))
              validate_context_rule(r, rule, num, lookup_count, false, nil)
            end
          end
        when 2
          read_coverage(r, abs + r.u16(abs + 2), num)
          class_def_off = r.u16(abs + 4)
          set_count = r.u16(abs + 6)
          r.need(abs, 8 + (set_count * 2))
          r.fail!("null classDef in context format 2") if class_def_off.zero?
          validate_class_def(r, abs + class_def_off, num, set_count)
          set_count.times do |i|
            off = r.u16(abs + 8 + (i * 2))
            next if off.zero?

            set = abs + off
            r.need(set, 2)
            rule_count = r.u16(set)
            r.need(set, 2 + (rule_count * 2))
            rule_count.times do |j|
              rule = set + r.u16(set + 2 + (j * 2))
              validate_context_rule(r, rule, num, lookup_count, true, set_count)
            end
          end
        when 3
          r.need(abs, 6)
          glyph_count = r.u16(abs + 2)
          seq_count = r.u16(abs + 4)
          pos = abs + 6
          r.need(pos, glyph_count * 2)
          glyph_count.times do |i|
            read_coverage(r, abs + r.u16(pos + (i * 2)), num)
          end
          pos += glyph_count * 2
          r.need(pos, seq_count * 4)
          validate_seq_lookup_records(r, pos, seq_count, glyph_count, lookup_count)
        else
          r.fail!("unsupported context format #{fmt}")
        end
      end

      def validate_context_rule(r, rule, num, lookup_count, class_based, class_limit)
        r.need(rule, 4)
        glyph_count = r.u16(rule)
        seq_count = r.u16(rule + 2)
        r.fail!("context rule has no glyphs") if glyph_count.zero?
        pos = rule + 4
        r.need(pos, (glyph_count - 1) * 2)
        (glyph_count - 1).times do |i|
          value = r.u16(pos + (i * 2))
          if class_based
            r.fail!("class #{value} >= classSetCount") if value >= class_limit
          elsif value >= num
            r.fail!("context glyph #{value} >= numGlyphs")
          end
        end
        pos += (glyph_count - 1) * 2
        r.need(pos, seq_count * 4)
        validate_seq_lookup_records(r, pos, seq_count, glyph_count, lookup_count)
      end

      def validate_seq_lookup_records(r, pos, count, glyph_count, lookup_count)
        count.times do |i|
          seq_index = r.u16(pos + (i * 4))
          lookup_index = r.u16(pos + (i * 4) + 2)
          r.fail!("sequence index #{seq_index} >= glyphCount") if seq_index >= glyph_count
          if lookup_count && lookup_index >= lookup_count
            r.fail!("lookup index #{lookup_index} >= lookupCount #{lookup_count}")
          end
        end
      end

      def validate_chain_context(r, abs, num, lookup_count)
        r.need(abs, 6)
        fmt = r.u16(abs)
        case fmt
        when 1
          cov = read_coverage(r, abs + r.u16(abs + 2), num)
          set_count = r.u16(abs + 4)
          r.need(abs, 6 + (set_count * 2))
          r.fail!("coverage count mismatch") unless cov.size == set_count
          set_count.times do |i|
            off = r.u16(abs + 6 + (i * 2))
            next if off.zero?

            set = abs + off
            r.need(set, 2)
            rule_count = r.u16(set)
            r.need(set, 2 + (rule_count * 2))
            rule_count.times do |j|
              rule = set + r.u16(set + 2 + (j * 2))
              validate_chain_rule(r, rule, num, lookup_count, false, nil)
            end
          end
        when 2
          read_coverage(r, abs + r.u16(abs + 2), num)
          back_cd = r.u16(abs + 4)
          input_cd = r.u16(abs + 6)
          look_cd = r.u16(abs + 8)
          set_count = r.u16(abs + 10)
          r.need(abs, 12 + (set_count * 2))
          r.fail!("null classDef in chaining context format 2") if back_cd.zero? || input_cd.zero? || look_cd.zero?
          validate_class_def(r, abs + back_cd, num, set_count)
          validate_class_def(r, abs + input_cd, num, set_count)
          validate_class_def(r, abs + look_cd, num, set_count)
          set_count.times do |i|
            off = r.u16(abs + 12 + (i * 2))
            next if off.zero?

            set = abs + off
            r.need(set, 2)
            rule_count = r.u16(set)
            r.need(set, 2 + (rule_count * 2))
            rule_count.times do |j|
              rule = set + r.u16(set + 2 + (j * 2))
              validate_chain_rule(r, rule, num, lookup_count, true, set_count)
            end
          end
        when 3
          pos = abs + 2
          pos, _back = validate_chain_coverage_array(r, abs, pos, num)
          pos, input_count = validate_chain_coverage_array(r, abs, pos, num)
          pos, _look = validate_chain_coverage_array(r, abs, pos, num)
          r.need(pos, 2)
          seq_count = r.u16(pos)
          pos += 2
          r.need(pos, seq_count * 4)
          validate_seq_lookup_records(r, pos, seq_count, input_count, lookup_count)
        else
          r.fail!("unsupported chaining context format #{fmt}")
        end
      end

      def validate_chain_coverage_array(r, sub_abs, pos, num)
        r.need(pos, 2)
        count = r.u16(pos)
        pos += 2
        r.need(pos, count * 2)
        count.times do |i|
          read_coverage(r, sub_abs + r.u16(pos + (i * 2)), num)
        end
        [pos + (count * 2), count]
      end

      def validate_chain_rule(r, rule, num, lookup_count, class_based, class_limit)
        pos, = validate_chain_glyph_array(r, rule, num, class_based, class_limit, false)
        pos, input_count = validate_chain_glyph_array(r, pos, num, class_based, class_limit, true)
        pos, = validate_chain_glyph_array(r, pos, num, class_based, class_limit, false)
        r.need(pos, 2)
        count = r.u16(pos)
        pos += 2
        r.need(pos, count * 4)
        validate_seq_lookup_records(r, pos, count, input_count, lookup_count)
      end

      # Reads { count, values[count] } or { count, values[count-1] } for
      # input glyph/class arrays. Returns [new_position, glyph_count].
      def validate_chain_glyph_array(r, pos, num, class_based, class_limit, input)
        r.need(pos, 2)
        count = r.u16(pos)
        pos += 2
        entries = if input
                    count.zero? ? -1 : count - 1
                  else
                    count
                  end
        r.fail!("input glyph count must be >= 1") if entries.negative?
        r.need(pos, entries * 2)
        entries.times do |i|
          value = r.u16(pos + (i * 2))
          if class_based
            r.fail!("class #{value} >= classSetCount") if value >= class_limit
          elsif value >= num
            r.fail!("chaining context glyph #{value} >= numGlyphs")
          end
        end
        [pos + (entries * 2), count]
      end

      # ---------- GPOS subtables ----------

      def validate_gpos_subtable(r, abs, type, num, lookup_count)
        case type
        when 1 then validate_single_pos(r, abs, num)
        when 2 then validate_pair_pos(r, abs, num)
        when 3 then validate_cursive_pos(r, abs, num)
        when 4 then validate_mark_base_pos(r, abs, num)
        when 5 then validate_mark_lig_pos(r, abs, num)
        when 6 then validate_mark_mark_pos(r, abs, num)
        when 7 then validate_context(r, abs, num, lookup_count)
        when 8 then validate_chain_context(r, abs, num, lookup_count)
        else
          r.fail!("unsupported GPOS lookup type #{type}")
        end
      end

      def value_record_size(fmt)
        r_bits = fmt & 0x00FF
        r_bits.to_s(2).count("1") * 2
      end

      def validate_single_pos(r, abs, num)
        r.need(abs, 6)
        fmt = r.u16(abs)
        cov_off = r.u16(abs + 2)
        value_format = r.u16(abs + 4)
        r.fail!("reserved valueFormat bits") if (value_format & ~0x00FF) != 0
        cov = read_coverage(r, abs + cov_off, num)
        size = value_record_size(value_format)
        case fmt
        when 1
          r.need(abs, 6 + size)
          validate_value_record(r, abs + 6, value_format, abs)
        when 2
          count = r.u16(abs + 6)
          r.need(abs, 8 + (count * size))
          r.fail!("coverage count mismatch") unless cov.size == count
          count.times do |i|
            validate_value_record(r, abs + 8 + (i * size), value_format, abs)
          end
        else
          r.fail!("unsupported SinglePos format #{fmt}")
        end
      end

      def validate_value_record(r, abs, value_format, base)
        index = (value_format & 0x000F).to_s(2).count("1")
        [0x0010, 0x0020, 0x0040, 0x0080].each do |bit|
          next if (value_format & bit).zero?

          off = r.u16(abs + (index * 2))
          r.need(base + off, 6) if off.positive?
          index += 1
        end
      end

      def validate_pair_pos(r, abs, num)
        r.need(abs, 10)
        fmt = r.u16(abs)
        cov = read_coverage(r, abs + r.u16(abs + 2), num)
        fmt1 = r.u16(abs + 4)
        fmt2 = r.u16(abs + 6)
        if (fmt1 & ~0x00FF) != 0 || (fmt2 & ~0x00FF) != 0
          r.fail!("reserved pair valueFormat bits")
        end
        size1 = value_record_size(fmt1)
        size2 = value_record_size(fmt2)
        case fmt
        when 1
          set_count = r.u16(abs + 8)
          r.need(abs, 10 + (set_count * 2))
          r.fail!("coverage count mismatch") unless cov.size == set_count
          set_count.times do |i|
            set = abs + r.u16(abs + 10 + (i * 2))
            r.need(set, 2)
            pair_count = r.u16(set)
            rec_size = 2 + size1 + size2
            r.need(set, 2 + (pair_count * rec_size))
            pair_count.times do |j|
              rec = set + 2 + (j * rec_size)
              second = r.u16(rec)
              r.fail!("second glyph #{second} >= numGlyphs") if second >= num
              validate_value_record(r, rec + 2, fmt1, abs)
              validate_value_record(r, rec + 2 + size1, fmt2, abs)
            end
          end
        when 2
          cd1_off = r.u16(abs + 8)
          cd2_off = r.u16(abs + 10)
          c1 = r.u16(abs + 12)
          c2 = r.u16(abs + 14)
          r.need(abs, 16)
          r.fail!("null classDef in PairPos format 2") if cd1_off.zero? || cd2_off.zero?
          validate_class_def(r, abs + cd1_off, num, c1)
          validate_class_def(r, abs + cd2_off, num, c2)
          rec_size = size1 + size2
          total = c1 * c2 * rec_size
          r.need(abs, 16 + total)
          # Validate device offsets only when there are value records; the
          # matrix may be large, so scan it when device bits are present.
          if (fmt1 | fmt2) & 0x00F0 != 0
            c1.times do |i|
              c2.times do |j|
                rec = abs + 16 + (((i * c2) + j) * rec_size)
                validate_value_record(r, rec, fmt1, abs)
                validate_value_record(r, rec + size1, fmt2, abs)
              end
            end
          end
        else
          r.fail!("unsupported PairPos format #{fmt}")
        end
      end

      def validate_anchor(r, abs)
        r.need(abs, 6)
        fmt = r.u16(abs)
        case fmt
        when 1 then r.need(abs, 6)
        when 2 then r.need(abs, 8)
        when 3
          r.need(abs, 10)
          x_dev = r.u16(abs + 6)
          y_dev = r.u16(abs + 8)
          r.need(abs + x_dev, 6) if x_dev.positive?
          r.need(abs + y_dev, 6) if y_dev.positive?
        else
          r.fail!("unsupported Anchor format #{fmt}")
        end
      end

      def validate_cursive_pos(r, abs, num)
        r.need(abs, 6)
        r.fail!("CursivePos format must be 1") unless r.u16(abs) == 1
        cov = read_coverage(r, abs + r.u16(abs + 2), num)
        count = r.u16(abs + 4)
        r.need(abs, 6 + (count * 4))
        r.fail!("coverage count mismatch") unless cov.size == count
        count.times do |i|
          rec = abs + 6 + (i * 4)
          entry = r.u16(rec)
          exit_o = r.u16(rec + 2)
          validate_anchor(r, abs + entry) if entry.positive?
          validate_anchor(r, abs + exit_o) if exit_o.positive?
        end
      end

      def validate_mark_array(r, abs, num_classes)
        r.need(abs, 2)
        count = r.u16(abs)
        r.need(abs, 2 + (count * 4))
        count.times do |i|
          rec = abs + 2 + (i * 4)
          mark_class = r.u16(rec)
          r.fail!("mark class #{mark_class} >= markClassCount") if mark_class >= num_classes
          anchor_off = r.u16(rec + 2)
          r.fail!("null mark anchor") if anchor_off.zero?
          validate_anchor(r, abs + anchor_off)
        end
        count
      end

      def validate_anchor_array(r, abs, num_classes)
        r.need(abs, 2)
        count = r.u16(abs)
        r.need(abs, 2 + (count * num_classes * 2))
        count.times do |i|
          num_classes.times do |j|
            off = r.u16(abs + 2 + (((i * num_classes) + j) * 2))
            validate_anchor(r, abs + off) if off.positive?
          end
        end
        count
      end

      def validate_mark_base_pos(r, abs, num)
        r.need(abs, 12)
        r.fail!("MarkBasePos format must be 1") unless r.u16(abs) == 1
        mark_cov = read_coverage(r, abs + r.u16(abs + 2), num)
        base_cov = read_coverage(r, abs + r.u16(abs + 4), num)
        classes = r.u16(abs + 6)
        mark_array = abs + r.u16(abs + 8)
        base_array = abs + r.u16(abs + 10)
        mark_count = validate_mark_array(r, mark_array, classes)
        base_count = validate_anchor_array(r, base_array, classes)
        r.fail!("mark coverage count mismatch") unless mark_count == mark_cov.size
        r.fail!("base coverage count mismatch") unless base_count == base_cov.size
      end

      def validate_mark_mark_pos(r, abs, num)
        r.need(abs, 12)
        r.fail!("MarkMarkPos format must be 1") unless r.u16(abs) == 1
        mark1_cov = read_coverage(r, abs + r.u16(abs + 2), num)
        mark2_cov = read_coverage(r, abs + r.u16(abs + 4), num)
        classes = r.u16(abs + 6)
        mark1_array = abs + r.u16(abs + 8)
        mark2_array = abs + r.u16(abs + 10)
        mark1_count = validate_mark_array(r, mark1_array, classes)
        mark2_count = validate_anchor_array(r, mark2_array, classes)
        r.fail!("mark1 coverage count mismatch") unless mark1_count == mark1_cov.size
        r.fail!("mark2 coverage count mismatch") unless mark2_count == mark2_cov.size
      end

      def validate_mark_lig_pos(r, abs, num)
        r.need(abs, 12)
        r.fail!("MarkLigPos format must be 1") unless r.u16(abs) == 1
        mark_cov = read_coverage(r, abs + r.u16(abs + 2), num)
        lig_cov = read_coverage(r, abs + r.u16(abs + 4), num)
        classes = r.u16(abs + 6)
        mark_array = abs + r.u16(abs + 8)
        lig_array = abs + r.u16(abs + 10)
        mark_count = validate_mark_array(r, mark_array, classes)
        r.need(lig_array, 2)
        lig_count = r.u16(lig_array)
        r.need(lig_array, 2 + (lig_count * 2))
        r.fail!("mark coverage count mismatch") unless mark_count == mark_cov.size
        r.fail!("ligature coverage count mismatch") unless lig_count == lig_cov.size
        lig_count.times do |i|
          off = r.u16(lig_array + 2 + (i * 2))
          r.fail!("null LigatureAttach offset") if off.zero?
          attach = lig_array + off
          r.need(attach, 2)
          comp_count = r.u16(attach)
          r.need(attach, 2 + (comp_count * classes * 2))
          comp_count.times do |c|
            classes.times do |k|
              anchor_off = r.u16(attach + 2 + (((c * classes) + k) * 2))
              validate_anchor(r, attach + anchor_off) if anchor_off.positive?
            end
          end
        end
      end

      # ---------- coverage / classdef ----------

      def read_coverage(r, abs, num)
        r.need(abs, 4)
        fmt = r.u16(abs)
        case fmt
        when 1
          count = r.u16(abs + 2)
          r.need(abs, 4 + (count * 2))
          glyphs = Array.new(count) { |i| r.u16(abs + 4 + (i * 2)) }
          glyphs.each_cons(2) do |prev, curr|
            r.fail!("Coverage glyphs are not strictly sorted") if curr <= prev
          end
        when 2
          count = r.u16(abs + 2)
          r.need(abs, 4 + (count * 6))
          glyphs = []
          expected = 0
          prev_end = -1
          count.times do |i|
            rec = abs + 4 + (i * 6)
            start_g = r.u16(rec)
            end_g = r.u16(rec + 2)
            start_index = r.u16(rec + 4)
            r.fail!("Coverage range start exceeds end") if end_g < start_g
            r.fail!("Coverage ranges overlap or are unsorted") if start_g <= prev_end
            r.fail!("Coverage range index mismatch") if start_index != expected

            (start_g..end_g).each { |g| glyphs << g }
            expected += end_g - start_g + 1
            prev_end = end_g
          end
        else
          r.fail!("unsupported Coverage format #{fmt}")
        end
        glyphs.each do |gid|
          r.fail!("coverage glyph #{gid} >= numGlyphs") if gid >= num
        end
        glyphs
      end

      def validate_class_def(r, abs, num, max_class)
        r.need(abs, 4)
        fmt = r.u16(abs)
        case fmt
        when 1
          start_g = r.u16(abs + 2)
          count = r.u16(abs + 4)
          r.need(abs, 6 + (count * 2))
          count.times do |i|
            gid = start_g + i
            r.fail!("classDef glyph #{gid} >= numGlyphs") if gid >= num
            value = r.u16(abs + 6 + (i * 2))
            r.fail!("class #{value} >= class count") if max_class && value >= max_class
          end
        when 2
          count = r.u16(abs + 2)
          r.need(abs, 4 + (count * 6))
          prev_end = -1
          count.times do |i|
            rec = abs + 4 + (i * 6)
            start_g = r.u16(rec)
            end_g = r.u16(rec + 2)
            value = r.u16(rec + 4)
            r.fail!("classDef range start exceeds end") if end_g < start_g
            r.fail!("classDef ranges overlap or are unsorted") if start_g <= prev_end
            r.fail!("classDef glyph #{end_g} >= numGlyphs") if end_g >= num
            r.fail!("class #{value} >= class count") if max_class && value >= max_class
            prev_end = end_g
          end
        else
          r.fail!("unsupported ClassDef format #{fmt}")
        end
      end

      # ---------- GDEF ----------

      def validate_gdef(data, num_glyphs, tag: "GDEF")
        r = Reader.new(data, tag)
        r.need(0, 12)
        version = r.u32(0)
        unless [0x00010000, 0x00010002, 0x00010003].include?(version)
          r.fail!("unsupported GDEF version 0x#{version.to_s(16)}")
        end
        header_len = if version >= 0x00010003
                       18
                     else
                       (version >= 0x00010002 ? 14 : 12)
                     end
        r.need(0, header_len)
        class_off = r.u16(4)
        attach_off = r.u16(6)
        lig_off = r.u16(8)
        mark_attach_off = r.u16(10)
        mark_sets_off = version >= 0x00010002 ? r.u16(12) : 0
        validate_class_def(r, class_off, num_glyphs, nil) if class_off.positive?
        validate_class_def(r, mark_attach_off, num_glyphs, nil) if mark_attach_off.positive?
        validate_attach_list(r, attach_off, num_glyphs) if attach_off.positive?
        validate_lig_caret_list(r, lig_off, num_glyphs) if lig_off.positive?
        if mark_sets_off.positive?
          r.need(mark_sets_off, 4)
          r.fail!("MarkGlyphSetsDef format must be 1") unless r.u16(mark_sets_off) == 1
          count = r.u16(mark_sets_off + 2)
          r.need(mark_sets_off, 4 + (count * 4))
          count.times do |i|
            cov_off = r.u32(mark_sets_off + 4 + (i * 4))
            read_coverage(r, mark_sets_off + cov_off, num_glyphs) if cov_off.positive?
          end
        end
      end

      def validate_attach_list(r, abs, num)
        r.need(abs, 4)
        cov = read_coverage(r, abs + r.u16(abs), num)
        count = r.u16(abs + 2)
        r.need(abs, 4 + (count * 2))
        r.fail!("coverage count mismatch") unless cov.size == count
        count.times do |i|
          off = r.u16(abs + 4 + (i * 2))
          next if off.zero?

          point = abs + off
          r.need(point, 2)
          point_count = r.u16(point)
          r.need(point, 2 + (point_count * 2))
        end
      end

      def validate_lig_caret_list(r, abs, num)
        r.need(abs, 4)
        cov = read_coverage(r, abs + r.u16(abs), num)
        count = r.u16(abs + 2)
        r.need(abs, 4 + (count * 2))
        r.fail!("coverage count mismatch") unless cov.size == count
        count.times do |i|
          off = r.u16(abs + 4 + (i * 2))
          lig = abs + off
          r.need(lig, 2)
          caret_count = r.u16(lig)
          r.need(lig, 2 + (caret_count * 2))
          caret_count.times do |j|
            caret = lig + r.u16(lig + 2 + (j * 2))
            r.need(caret, 4)
            fmt = r.u16(caret)
            case fmt
            when 1 then r.need(caret, 4)
            when 2 then r.need(caret, 6)
            when 3
              r.need(caret, 6)
              dev_off = r.u16(caret + 4)
              r.need(caret + dev_off, 6) if dev_off.positive?
            else
              r.fail!("unsupported CaretValue format #{fmt}")
            end
          end
        end
      end
    end
  end
end
