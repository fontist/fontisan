# frozen_string_literal: true

module Fontisan
  module Subset
    # Own-code layout-aware subsetting for GSUB, GPOS and GDEF (fontisan#497).
    #
    # Mirrors the fontisan-rs engine implementation byte-for-byte: coverage
    # intersection, glyph-ID and class-definition remapping, device and
    # VariationIndex offset rebasing, empty subtable/lookup/feature pruning
    # with script/feature/lookup index remapping, GSUB glyph closure, post v3
    # and name ID 0-6 pruning.
    module Layout
      class Abort < StandardError
      end

      DEFAULT_FEATURES = %w[
        BUZZ Buzz HARF Harf abvf abvm abvs akhn blwf blwm blws calt ccmp cfar
        chws cjct clig cswh curs dist dnom fin2 fin3 fina frac half haln halt
        init isol jalt kern liga ljmo locl ltra ltrm mark med2 medi mkmk mset
        nukt numr pref pres pstf psts rand rclt rkrf rlig rphf rtla rtlm rvrn
        stch tjmo valt vatu vchw vert vhal vjmo vkrn vpal vrt2
      ].map { |tag| tag.b.freeze }.freeze

      WEB_LAYOUT_TABLES = [
        "cmap", "head", "hhea", "hmtx", "maxp", "name", "OS/2", "post",
        "loca", "glyf", "CFF ", "CFF2", "GSUB", "GPOS", "GDEF", "CBDT", "CBLC",
        "BASE", "JSTF", "VORG", "MATH", "COLR", "CPAL", "SVG ", "sbix",
        "kern", "vhea", "vmtx"
      ].freeze

      FeatureRec = Struct.new(:tag, :lookups)

      class << self
        # Layout-aware subsetting applies to the web profile when requested.
        def enabled?(options)
          options.layout_subset == true && options.profile.to_s == "web"
        end

        # The web profile table list with GDEF inserted after GPOS.
        def web_profile_tables
          tables = Profile.for_name("web")
          if !tables.include?("GDEF") && (index = tables.index("GPOS"))
            tables.insert(index + 1, "GDEF")
          end
          tables
        end

        # ---------- byte helpers ----------

        def abort!
          raise Abort
        end

        def opt16(data, off)
          return nil if off.negative?

          b = data.byteslice(off, 2)
          return nil if b.nil? || b.bytesize < 2

          b.unpack1("n")
        end

        def need16(data, off)
          v = opt16(data, off)
          abort! if v.nil?
          v
        end

        def opt32(data, off)
          return nil if off.negative?

          b = data.byteslice(off, 4)
          return nil if b.nil? || b.bytesize < 4

          b.unpack1("N")
        end

        def need32(data, off)
          v = opt32(data, off)
          abort! if v.nil?
          v
        end

        def need_i16(data, off)
          v = need16(data, off)
          v >= 0x8000 ? v - 0x10000 : v
        end

        def p16(out, v)
          abort! if v.nil? || v.negative? || v > 0xffff
          out << [v].pack("n")
        end

        def p32(out, v)
          abort! if v.nil? || v.negative? || v > 0xffffffff
          out << [v].pack("N")
        end

        def bin
          String.new(encoding: Encoding::BINARY)
        end

        def slice(data, off)
          return nil if off.negative? || off > data.bytesize

          data.byteslice(off, data.bytesize - off)
        end

        def read_bytes(data, off, len)
          return nil if off.negative? || len.negative?

          b = data.byteslice(off, len)
          return nil if b.nil? || b.bytesize < len

          b
        end

        # ---------- coverage and class definitions ----------

        def read_coverage(data, off)
          case opt16(data, off)
          when 1
            count = need16(data, off + 2)
            Array.new(count) { |i| need16(data, off + 4 + (i * 2)) }
          when 2
            count = need16(data, off + 2)
            glyphs = []
            count.times do |i|
              base = off + 4 + (i * 6)
              start_g = need16(data, base)
              end_g = need16(data, base + 2)
              abort! if end_g < start_g
              (start_g..end_g).each do |g|
                glyphs << g
                abort! if glyphs.length > 65_536
              end
            end
            glyphs
          end
        rescue Abort
          nil
        end

        def write_coverage(glyphs)
          out = bin
          p16(out, 1)
          p16(out, glyphs.length)
          glyphs.each { |g| p16(out, g) }
          out
        end

        def read_class_def(data, off)
          map = {}
          case opt16(data, off)
          when 1
            start_g = need16(data, off + 2)
            count = need16(data, off + 4)
            count.times do |i|
              cls = need16(data, off + 6 + (i * 2))
              map[(start_g + i) & 0xffff] = cls
            end
          when 2
            count = need16(data, off + 2)
            count.times do |i|
              base = off + 4 + (i * 6)
              start_g = need16(data, base)
              end_g = need16(data, base + 2)
              cls = need16(data, base + 4)
              abort! if end_g < start_g
              (start_g..end_g).each { |g| map[g] = cls }
            end
          else
            return nil
          end
          map
        rescue Abort
          nil
        end

        def write_class_def(map)
          ranges = []
          map.keys.sort.each do |g|
            c = map[g]
            next if c.zero?

            last = ranges.last
            if last && last[2] == c && last[1] < 0xffff && last[1] + 1 == g
              last[1] = g
              next
            end
            ranges << [g, g, c]
          end
          out = bin
          p16(out, 2)
          p16(out, ranges.length)
          ranges.each do |s, e, c|
            p16(out, s)
            p16(out, e)
            p16(out, c)
          end
          out
        end

        def subset_coverage(data, off, mapping)
          glyphs = read_coverage(data, off)
          return nil if glyphs.nil?

          new_glyphs = []
          glyphs.each do |g|
            ng = mapping.new_id(g)
            new_glyphs << ng if ng
          end
          return nil if new_glyphs.empty?

          write_coverage(new_glyphs)
        end

        def map_gid(mapping, gid)
          mapping.new_id(gid)
        end

        def read_u16_array(data, off)
          count = need16(data, off)
          Array.new(count) { |i| need16(data, off + 2 + (i * 2)) }
        rescue Abort
          nil
        end

        # ---------- lookup reference remapping ----------

        def identity_refs(alive)
          alive.to_h { |i| [i, i] }
        end

        def rewrite_records(refs, data, base, count, out)
          kept = 0
          count.times do |i|
            seq = need16(data, base + (i * 4))
            idx = need16(data, base + (i * 4) + 2)
            new_idx = refs[idx]
            next if new_idx.nil?

            p16(out, seq)
            p16(out, new_idx)
            kept += 1
          end
          kept
        rescue Abort
          nil
        end

        # ---------- feature/script/lookup pruning pipeline ----------

        def read_feature_records(data, feature_off)
          count = need16(data, feature_off)
          Array.new(count) do |i|
            rec = feature_off + 2 + (i * 6)
            tag = read_bytes(data, rec, 4)
            abort! if tag.nil?
            off = need16(data, rec + 4)
            feat = feature_off + off
            lcount = need16(data, feat + 2)
            lookups = Array.new(lcount) { |j| need16(data, feat + 4 + (j * 2)) }
            FeatureRec.new(tag, lookups)
          end
        rescue Abort
          nil
        end

        def collect_langsys_features(data, abs, out)
          req = need16(data, abs + 2)
          out << req if req != 0xffff
          count = need16(data, abs + 4)
          count.times { |i| out << need16(data, abs + 6 + (i * 2)) }
          true
        rescue Abort
          nil
        end

        def collect_script_features(data, script_off)
          count = need16(data, script_off)
          out = []
          count.times do |i|
            rec = script_off + 2 + (i * 6)
            off = need16(data, rec + 4)
            abs = script_off + off
            default_off = need16(data, abs)
            if (default_off != 0) && !collect_langsys_features(data, abs + default_off, out)
              return nil
            end

            lang_count = need16(data, abs + 2)
            lang_count.times do |j|
              lrec = abs + 4 + (j * 6)
              loff = need16(data, lrec + 4)
              return nil unless collect_langsys_features(data, abs + loff, out)
            end
          end
          out.uniq.sort
        rescue Abort
          nil
        end

        def context_rule_records_pos(data, rule)
          glyph_count = need16(data, rule)
          subst_count = need16(data, rule + 2)
          return nil if glyph_count.zero?

          [rule + 4 + ((glyph_count - 1) * 2), subst_count]
        rescue Abort
          nil
        end

        def chain_rule_records_pos(data, rule)
          pos = rule
          bt = need16(data, pos)
          pos += 2 + (bt * 2)
          input_count = need16(data, pos)
          pos += 2
          return nil if input_count.zero?

          pos += (input_count - 1) * 2
          lk = need16(data, pos)
          pos += 2 + (lk * 2)
          subst_count = need16(data, pos)
          pos += 2
          [pos, subst_count]
        rescue Abort
          nil
        end

        def collect_subtable_refs(lookup_type, data, is_gpos, out)
          ext = is_gpos ? 9 : 7
          if lookup_type == ext
            if opt16(data, 0) == 1
              inner = opt16(data, 2)
              off = opt32(data, 4)
              if inner && off
                d = slice(data, off)
                collect_subtable_refs(inner, d, is_gpos, out) if d
              end
            end
            return
          end
          context_type = is_gpos ? 7 : 5
          chain_type = is_gpos ? 8 : 6
          return if lookup_type != context_type && lookup_type != chain_type

          chain = lookup_type == chain_type
          fmt = opt16(data, 0)
          return if fmt.nil?

          add_records = lambda do |pos, count|
            count.times do |j|
              li = opt16(data, pos + (j * 4) + 2)
              out << li if li
            end
          end
          case fmt
          when 1
            set_count = opt16(data, 4)
            return if set_count.nil?

            set_count.times do |i|
              set_off = opt16(data, 6 + (i * 2))
              return if set_off.nil?

              rule_count = opt16(data, set_off)
              return if rule_count.nil?

              rule_count.times do |r|
                rule_off = opt16(data, set_off + 2 + (r * 2))
                return if rule_off.nil?

                rule = set_off + rule_off
                rec = chain ? chain_rule_records_pos(data, rule) : context_rule_records_pos(data, rule)
                add_records.call(rec[0], rec[1]) if rec
              end
            end
          when 2
            base, set_count = if chain
                                [12, opt16(data, 10)]
                              else
                                [8, opt16(data, 6)]
                              end
            return if set_count.nil?

            set_count.times do |i|
              set_off = opt16(data, base + (i * 2))
              next if set_off.nil? || set_off.zero?

              rule_count = opt16(data, set_off)
              next if rule_count.nil?

              rule_count.times do |r|
                rule_off = opt16(data, set_off + 2 + (r * 2))
                next if rule_off.nil?

                rule = set_off + rule_off
                rec = chain ? chain_rule_records_pos(data, rule) : context_rule_records_pos(data, rule)
                add_records.call(rec[0], rec[1]) if rec
              end
            end
          when 3
            pos = 2
            if chain
              2.times do
                count = opt16(data, pos)
                return if count.nil?

                pos += 2 + (count * 2)
              end
              lk_count = opt16(data, pos)
              return if lk_count.nil?

              pos += 2 + (lk_count * 2)
            else
              input_count = opt16(data, pos)
              return if input_count.nil?

              pos += 2 + (input_count * 2)
            end
            rec_count = opt16(data, pos)
            return if rec_count.nil?

            pos += 2
            add_records.call(pos, rec_count)
          end
        end

        def collect_reachable_lookups(data, lookup_off, roots, is_gpos)
          ld = slice(data, lookup_off)
          return nil if ld.nil?

          count = need16(ld, 0)
          reach = roots.uniq
          queue = roots.uniq
          until queue.empty?
            idx = queue.pop
            i = idx
            next if i >= count

            off = need16(ld, 2 + (i * 2))
            lookup = slice(ld, off)
            return nil if lookup.nil?

            ltype = need16(lookup, 0)
            sub_count = need16(lookup, 4)
            refs = []
            sub_count.times do |s|
              soff = opt16(lookup, 6 + (s * 2))
              next if soff.nil?

              sub = slice(lookup, soff)
              collect_subtable_refs(ltype, sub, is_gpos, refs) if sub
            end
            refs.each do |r|
              unless reach.include?(r)
                reach << r
                queue << r
              end
            end
          end
          reach
        rescue Abort
          nil
        end

        def rebuild_langsys(data, abs, feat_map)
          req = need16(data, abs + 2)
          count = need16(data, abs + 4)
          feats = []
          count.times do |i|
            fi = need16(data, abs + 6 + (i * 2))
            nf = feat_map[fi]
            feats << nf if nf
          end
          req_new = req == 0xffff ? 0xffff : feat_map.fetch(req, 0xffff)
          return nil if feats.empty? && req_new == 0xffff

          out = bin
          p16(out, 0)
          p16(out, req_new)
          p16(out, feats.length)
          feats.each { |f| p16(out, f) }
          out
        rescue Abort
          nil
        end

        def rebuild_scripts(data, script_off, feat_map)
          count = need16(data, script_off)
          records = []
          count.times do |i|
            rec = script_off + 2 + (i * 6)
            tag = read_bytes(data, rec, 4)
            abort! if tag.nil?
            off = need16(data, rec + 4)
            abs = script_off + off
            default_off = need16(data, abs)
            default_ls = if default_off != 0
                           rebuild_langsys(data, abs + default_off, feat_map)
                         end
            lang_count = need16(data, abs + 2)
            langs = []
            lang_count.times do |j|
              lrec = abs + 4 + (j * 6)
              ltag = read_bytes(data, lrec, 4)
              abort! if ltag.nil?
              loff = need16(data, lrec + 4)
              b = rebuild_langsys(data, abs + loff, feat_map)
              langs << [ltag, b] if b
            end
            next if default_ls.nil? && langs.empty?

            header_len = 4 + (langs.length * 6)
            pos = header_len
            default_pos = 0
            default_bytes = bin
            if default_ls
              default_pos = p16_limit(pos)
              pos += default_ls.bytesize
              default_bytes = default_ls
            end
            lang_offs = []
            lang_bytes = bin
            langs.map(&:last).each do |b|
              lang_offs << p16_limit(pos)
              pos += b.bytesize
              lang_bytes << b
            end
            sb = bin
            p16(sb, default_pos)
            p16(sb, langs.length)
            langs.each_with_index do |(ltag, _), idx|
              sb << ltag
              p16(sb, lang_offs[idx])
            end
            sb << default_bytes
            sb << lang_bytes
            records << [tag, sb]
          end
          out = bin
          header_len = 2 + (records.length * 6)
          pos = header_len
          offs = []
          records.map(&:last).each do |b|
            offs << p16_limit(pos)
            pos += b.bytesize
          end
          p16(out, records.length)
          records.each_with_index do |(tag, _), idx|
            out << tag
            p16(out, offs[idx])
          end
          records.map(&:last).each { |b| out << b }
          out
        rescue Abort
          nil
        end

        def p16_limit(v)
          abort! if v.negative? || v > 0xffff
          v
        end

        def build_feature_list(kept)
          tables = []
          kept.each do |tag, lookups|
            t = bin
            p16(t, 0)
            p16(t, lookups.length)
            lookups.each { |l| p16(t, l) }
            tables << [tag, t]
          end
          header_len = 2 + (tables.length * 6)
          pos = header_len
          offs = []
          tables.map(&:last).each do |t|
            offs << p16_limit(pos)
            pos += t.bytesize
          end
          out = bin
          p16(out, tables.length)
          tables.each_with_index do |(tag, _), idx|
            out << tag
            p16(out, offs[idx])
          end
          tables.map(&:last).each { |t| out << t }
          out
        rescue Abort
          nil
        end

        def subset_gsub(data, mapping)
          subset_layout(data, mapping, false)
        end

        def subset_gpos(data, mapping)
          subset_layout(data, mapping, true)
        end

        def subset_condition_set(data, abs)
          count = need16(data, abs)
          conds = []
          count.times do |i|
            off = need32(data, abs + 2 + (i * 4))
            b = read_bytes(data, abs + off, 8)
            return nil if b.nil?

            conds << b
          end
          pos = 2 + (count * 4)
          offs = []
          conds.each do |c|
            offs << pos
            pos += c.bytesize
          end
          out = bin
          p16(out, count)
          offs.each { |o| p32(out, o) }
          conds.each { |c| out << c }
          out
        rescue Abort
          nil
        end

        def subset_alternate_feature(data, abs, lookup_map)
          lookup_count = need16(data, abs + 2)
          lookups = []
          lookup_count.times do |i|
            old = need16(data, abs + 4 + (i * 2))
            new_lookup = lookup_map[old]
            lookups << new_lookup unless new_lookup.nil?
          end
          return nil if lookups.empty?

          out = bin
          p16(out, 0)
          p16(out, lookups.length)
          lookups.each { |l| p16(out, l) }
          out
        rescue Abort
          nil
        end

        def subset_feature_table_substitution(data, abs, feat_map, lookup_map)
          count = need16(data, abs + 4)
          recs = []
          count.times do |i|
            rec = abs + 6 + (i * 6)
            old_fi = need16(data, rec)
            new_fi = feat_map[old_fi]
            next if new_fi.nil?

            feat_off = need32(data, rec + 2)
            bytes = subset_alternate_feature(data, abs + feat_off, lookup_map)
            next if bytes.nil?

            recs << [new_fi, bytes]
          end
          return nil if recs.empty?

          pos = 6 + (recs.length * 6)
          offs = []
          recs.map(&:last).each do |b|
            offs << pos
            pos += b.bytesize
          end
          out = bin
          p16(out, 1)
          p16(out, 0)
          p16(out, recs.length)
          recs.each_with_index do |(fi, _), idx|
            p16(out, fi)
            p32(out, offs[idx])
          end
          recs.map(&:last).each { |b| out << b }
          out
        rescue Abort
          nil
        end

        def subset_feature_variations(data, fv_off, feat_map, lookup_map)
          count = need32(data, fv_off + 4)
          records = []
          count.times do |i|
            rec = fv_off + 8 + (i * 8)
            cond_off = need32(data, rec)
            fts_off = need32(data, rec + 4)
            fts = subset_feature_table_substitution(data, fv_off + fts_off, feat_map, lookup_map)
            next if fts.nil?

            cond = if cond_off != 0
                     c = subset_condition_set(data, fv_off + cond_off)
                     return nil if c.nil?

                     c
                   end
            records << [cond, fts]
          end
          return nil if records.empty?

          pos = 8 + (records.length * 8)
          entries = []
          bodies = bin
          records.each do |cond, fts|
            coff = 0
            if cond
              coff = pos
              bodies << cond
              pos += cond.bytesize
            end
            foff = pos
            bodies << fts
            pos += fts.bytesize
            entries << [coff, foff]
          end
          out = bin
          p16(out, 1)
          p16(out, 0)
          p32(out, entries.length)
          entries.each do |c, f|
            p32(out, c)
            p32(out, f)
          end
          out << bodies
          out
        rescue Abort
          nil
        end

        def subset_layout(data, mapping, is_gpos)
          return nil if data.bytesize < 10

          major = need16(data, 0)
          minor = need16(data, 2)
          script_off = need16(data, 4)
          feature_off = need16(data, 6)
          lookup_off = need16(data, 8)
          feature_var_off = minor >= 1 ? (opt32(data, 10) || 0) : 0
          features = read_feature_records(data, feature_off)
          return nil if features.nil?

          referenced = collect_script_features(data, script_off)
          return nil if referenced.nil?

          roots = []
          features.each_with_index do |rec, i|
            next unless referenced.include?(i)
            next unless DEFAULT_FEATURES.include?(rec.tag)

            roots.concat(rec.lookups)
          end
          reachable = collect_reachable_lookups(data, lookup_off, roots, is_gpos)
          return nil if reachable.nil?

          lookup_data = slice(data, lookup_off)
          return nil if lookup_data.nil?

          lookup_count = need16(lookup_data, 0)
          alive = reachable.uniq.sort
          loop do
            refs = identity_refs(alive)
            nxt = []
            alive.each do |old_idx|
              i = old_idx
              next if i >= lookup_count

              off = need16(lookup_data, 2 + (i * 2))
              d = slice(lookup_data, off)
              nxt << old_idx if d && !subset_lookup(d, mapping, is_gpos, refs).nil?
            end
            break if nxt == alive

            alive = nxt
          end
          lookup_map = {}
          alive.each_with_index { |old_idx, new_idx| lookup_map[old_idx] = new_idx }
          refs = lookup_map
          kept_lookups = alive.map do |old_idx|
            off = need16(lookup_data, 2 + (old_idx * 2))
            d = slice(lookup_data, off)
            abort! if d.nil?
            r = subset_lookup(d, mapping, is_gpos, refs)
            abort! if r.nil?
            r
          end
          lookup_list = bin
          p16(lookup_list, kept_lookups.length)
          pos = 2 + (kept_lookups.length * 2)
          offs = []
          kept_lookups.each do |b|
            offs << p16_limit(pos)
            pos += b.bytesize
          end
          offs.each { |o| p16(lookup_list, o) }
          kept_lookups.each { |b| lookup_list << b }

          feat_map = {}
          kept_feats = []
          features.each_with_index do |rec, i|
            next unless referenced.include?(i)
            next unless DEFAULT_FEATURES.include?(rec.tag)

            lookups = rec.lookups.filter_map { |l| lookup_map[l] }
            next if lookups.empty?

            feat_map[i] = kept_feats.length
            kept_feats << [rec.tag, lookups]
          end
          script_list = rebuild_scripts(data, script_off, feat_map)
          feature_list = build_feature_list(kept_feats)
          return nil if script_list.nil? || feature_list.nil?

          fv_bytes = if minor >= 1 && feature_var_off != 0
                       subset_feature_variations(data, feature_var_off, feat_map, lookup_map)
                     end
          header_len = minor >= 1 ? 14 : 10
          script_pos = header_len
          feature_pos = script_pos + script_list.bytesize
          lookup_pos = feature_pos + feature_list.bytesize
          fv_pos = lookup_pos + lookup_list.bytesize
          out = bin
          p16(out, major)
          p16(out, minor)
          p16(out, script_pos)
          p16(out, feature_pos)
          p16(out, lookup_pos)
          if minor >= 1
            p32(out, fv_bytes ? fv_pos : 0)
          end
          out << script_list
          out << feature_list
          out << lookup_list
          out << fv_bytes if fv_bytes
          out
        rescue Abort
          nil
        end

        def subset_lookup(data, mapping, is_gpos, refs)
          lookup_type = need16(data, 0)
          flag = need16(data, 2)
          sub_count = need16(data, 4)
          has_mark_filter = (flag & 0x0010) != 0
          header_size = 6 + (sub_count * 2) + (has_mark_filter ? 1 : 0)
          return nil if data.bytesize < header_size

          mark_filter = has_mark_filter ? need16(data, 6 + (sub_count * 2)) : 0
          subs = []
          sub_count.times do |i|
            off = need16(data, 6 + (i * 2))
            d = slice(data, off)
            abort! if d.nil?
            b = subset_subtable(lookup_type, d, mapping, is_gpos, refs)
            subs << b if b
          end
          return nil if subs.empty?

          out = bin
          p16(out, lookup_type)
          p16(out, flag)
          p16(out, subs.length)
          pos = 6 + (subs.length * 2) + (has_mark_filter ? 2 : 0)
          offsets = []
          subs.each do |s|
            offsets << p16_limit(pos)
            pos += s.bytesize
          end
          offsets.each { |o| p16(out, o) }
          p16(out, mark_filter) if has_mark_filter
          subs.each { |s| out << s }
          out
        rescue Abort
          nil
        end

        def subset_subtable(lookup_type, data, mapping, is_gpos, refs)
          ext_type = is_gpos ? 9 : 7
          if lookup_type == ext_type
            return nil if need16(data, 0) != 1

            inner_type = need16(data, 2)
            ext_off = need32(data, 4)
            d = slice(data, ext_off)
            abort! if d.nil?
            inner = subset_typed(inner_type, d, mapping, is_gpos, refs)
            return nil if inner.nil?

            out = bin
            p16(out, 1)
            p16(out, inner_type)
            p32(out, 8)
            out << inner
            return out
          end
          subset_typed(lookup_type, data, mapping, is_gpos, refs)
        rescue Abort
          nil
        end

        def subset_typed(lookup_type, data, mapping, is_gpos, refs)
          if is_gpos
            case lookup_type
            when 1 then subset_single_pos(data, mapping)
            when 2 then subset_pair_pos(data, mapping)
            when 3 then subset_cursive_pos(data, mapping)
            when 4 then subset_mark_base(data, mapping)
            when 5 then subset_mark_lig(data, mapping)
            when 6 then subset_mark_mark(data, mapping)
            when 7 then subset_context(data, mapping, refs)
            when 8 then subset_chain_context(data, mapping, refs)
            end
          else
            case lookup_type
            when 1 then subset_single_subst(data, mapping)
            when 2 then subset_multiple_subst(data, mapping)
            when 3 then subset_alternate_subst(data, mapping)
            when 4 then subset_ligature_subst(data, mapping)
            when 5 then subset_context(data, mapping, refs)
            when 6 then subset_chain_context(data, mapping, refs)
            when 8 then subset_reverse_chain_subst(data, mapping)
            end
          end
        end

        # ---------- GSUB substitution builders ----------

        def class_of(class_def, glyph_id)
          glyph_id <= 0xffff ? (class_def[glyph_id] || 0) : 0
        end

        def present_classes(class_def, mapping)
          out = {}
          mapping.old_ids.each { |glyph| out[class_of(class_def, glyph)] = true }
          out
        end

        def remap_class_def(cd_old, mapping)
          new_map = {}
          mapping.old_ids.each do |g|
            next if g > 0xffff

            ng = mapping.new_id(g)
            next if ng.nil? || ng > 0xffff

            c = cd_old[g]
            new_map[ng] = c unless c.nil?
          end
          new_map
        end

        def subset_single_subst(data, mapping)
          format = need16(data, 0)
          cov_off = need16(data, 2)
          glyphs = read_coverage(data, cov_off)
          return nil if glyphs.nil?

          cov = []
          subs = []
          case format
          when 1
            delta = need_i16(data, 4)
            glyphs.each do |g|
              target = (g + delta) & 0xffff
              ng = mapping.new_id(g)
              nt = map_gid(mapping, target)
              next if ng.nil? || nt.nil?

              cov << ng
              subs << nt
            end
          when 2
            count = need16(data, 4)
            glyphs.first(count).each_with_index do |g, i|
              target = need16(data, 6 + (i * 2))
              ng = mapping.new_id(g)
              nt = map_gid(mapping, target)
              next if ng.nil? || nt.nil?

              cov << ng
              subs << nt
            end
          else
            return nil
          end
          return nil if cov.empty?

          cov_bytes = write_coverage(cov)
          out = bin
          p16(out, 2)
          p16(out, 6 + (subs.length * 2))
          p16(out, subs.length)
          subs.each { |s| p16(out, s) }
          out << cov_bytes
          out
        rescue Abort
          nil
        end

        def subset_multiple_subst(data, mapping)
          return nil if need16(data, 0) != 1

          seq_count = need16(data, 4)
          cov_off = need16(data, 2)
          glyphs = read_coverage(data, cov_off)
          return nil if glyphs.nil?

          cov = []
          seqs = []
          glyphs.first(seq_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            seq_off = need16(data, 6 + (i * 2))
            seq = read_u16_array(data, seq_off)
            return nil if seq.nil?

            mapped = []
            ok = true
            seq.each do |s|
              ns = map_gid(mapping, s)
              if ns.nil?
                ok = false
                break
              end
              mapped << ns
            end
            if ok && !mapped.empty?
              cov << ng
              seqs << mapped
            end
          end
          return nil if cov.empty?

          write_sequence_subtable(cov, seqs)
        rescue Abort
          nil
        end

        def write_sequence_subtable(cov_glyphs, seqs)
          cov = write_coverage(cov_glyphs)
          cov_pos = 6 + (seqs.length * 2)
          body = bin
          offsets = []
          pos = cov_pos + cov.bytesize
          seqs.each do |seq|
            b = bin
            p16(b, seq.length)
            seq.each { |g| p16(b, g) }
            offsets << p16_limit(pos)
            pos += b.bytesize
            body << b
          end
          out = bin
          p16(out, 1)
          p16(out, cov_pos)
          p16(out, seqs.length)
          offsets.each { |off| p16(out, off) }
          out << cov
          out << body
          out
        rescue Abort
          nil
        end

        def subset_alternate_subst(data, mapping)
          return nil if need16(data, 0) != 1

          set_count = need16(data, 4)
          cov_off = need16(data, 2)
          glyphs = read_coverage(data, cov_off)
          return nil if glyphs.nil?

          cov = []
          sets = []
          glyphs.first(set_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            set_off = need16(data, 6 + (i * 2))
            set = read_u16_array(data, set_off)
            return nil if set.nil?

            mapped = set.filter_map { |s| map_gid(mapping, s) }
            next if mapped.empty?

            cov << ng
            sets << mapped
          end
          return nil if cov.empty?

          write_sequence_subtable(cov, sets)
        rescue Abort
          nil
        end

        def subset_ligature_subst(data, mapping)
          return nil if need16(data, 0) != 1

          set_count = need16(data, 4)
          cov_off = need16(data, 2)
          glyphs = read_coverage(data, cov_off)
          return nil if glyphs.nil?

          cov = []
          lig_sets = []
          glyphs.first(set_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            set_off = need16(data, 6 + (i * 2))
            lig_count = need16(data, set_off)
            ligs = []
            lig_count.times do |j|
              lig_off = set_off + need16(data, set_off + 2 + (j * 2))
              lig_new = map_gid(mapping, need16(data, lig_off))
              next if lig_new.nil?

              comp_count = need16(data, lig_off + 2)
              comps = []
              ok = true
              (1...comp_count).each do |k|
                c = need16(data, lig_off + 4 + ((k - 1) * 2))
                nc = map_gid(mapping, c)
                if nc.nil?
                  ok = false
                  break
                end
                comps << nc
              end
              ligs << [lig_new, comps] if ok
            end
            next if ligs.empty?

            cov << ng
            lig_sets << ligs
          end
          return nil if cov.empty?

          cov_bytes = write_coverage(cov)
          cov_pos = 6 + (lig_sets.length * 2)
          body = bin
          set_offsets = []
          pos = cov_pos + cov_bytes.bytesize
          lig_sets.each do |set|
            set_start = pos
            lig_body = bin
            lig_offsets = []
            lig_pos = 2 + (set.length * 2)
            set.each do |lig_glyph, comps|
              lb = bin
              p16(lb, lig_glyph)
              p16(lb, comps.length + 1)
              comps.each { |c| p16(lb, c) }
              lig_offsets << p16_limit(lig_pos)
              lig_pos += lb.bytesize
              lig_body << lb
            end
            set_bytes = bin
            p16(set_bytes, set.length)
            lig_offsets.each { |off| p16(set_bytes, off) }
            set_bytes << lig_body
            set_offsets << p16_limit(set_start)
            pos += set_bytes.bytesize
            body << set_bytes
          end
          out = bin
          p16(out, 1)
          p16(out, cov_pos)
          p16(out, lig_sets.length)
          set_offsets.each { |off| p16(out, off) }
          out << cov_bytes
          out << body
          out
        rescue Abort
          nil
        end

        # ---------- contextual substitutions ----------

        def subset_context(data, mapping, refs)
          case need16(data, 0)
          when 1 then subset_context_fmt1(data, mapping, refs)
          when 2 then subset_context_fmt2(data, mapping, refs)
          when 3 then subset_context_fmt3(data, mapping, refs)
          end
        rescue Abort
          nil
        end

        def subset_context_fmt1(data, mapping, refs)
          cov_off = need16(data, 2)
          set_count = need16(data, 4)
          glyphs = read_coverage(data, cov_off)
          return nil if glyphs.nil?

          kept_cov = []
          sets = []
          glyphs.first(set_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil? || ng > 0xffff

            set_off = need16(data, 6 + (i * 2))
            rule_count = need16(data, set_off)
            rules = []
            rule_count.times do |r|
              rule_off = need16(data, set_off + 2 + (r * 2))
              rule = set_off + rule_off
              glyph_count = need16(data, rule)
              subst_count = need16(data, rule + 2)
              next if glyph_count.zero?

              inputs = []
              ok = true
              (0...(glyph_count - 1)).each do |k|
                x = map_gid(mapping, need16(data, rule + 4 + (k * 2)))
                if x.nil?
                  ok = false
                  break
                end
                inputs << x
              end
              next unless ok

              rec_base = rule + 4 + ((glyph_count - 1) * 2)
              recs = bin
              kept = rewrite_records(refs, data, rec_base, subst_count, recs)
              return nil if kept.nil? || kept.zero?

              rb = bin
              p16(rb, glyph_count)
              p16(rb, kept)
              inputs.each { |x| p16(rb, x) }
              rb << recs
              rules << rb
            end
            next if rules.empty?

            sb = bin
            p16(sb, rules.length)
            p = 2 + (rules.length * 2)
            offs = []
            rules.each do |r|
              offs << p16_limit(p)
              p += r.bytesize
            end
            offs.each { |o| p16(sb, o) }
            rules.each { |r| sb << r }
            kept_cov << ng
            sets << sb
          end
          return nil if kept_cov.empty?

          cov_bytes = write_coverage(kept_cov)
          cov_pos = 6 + (sets.length * 2)
          pos = cov_pos + cov_bytes.bytesize
          set_offs = []
          sets.each do |s|
            set_offs << p16_limit(pos)
            pos += s.bytesize
          end
          out = bin
          p16(out, 1)
          p16(out, cov_pos)
          p16(out, sets.length)
          set_offs.each { |o| p16(out, o) }
          out << cov_bytes
          sets.each { |s| out << s }
          out
        rescue Abort
          nil
        end

        def subset_context_fmt2(data, mapping, refs)
          cov_off = need16(data, 2)
          cd_off = need16(data, 4)
          set_count = need16(data, 6)
          glyphs = read_coverage(data, cov_off)
          return nil if glyphs.nil?

          cd = read_class_def(data, cd_off)
          return nil if cd.nil?

          present = present_classes(cd, mapping)
          kept_cov = []
          class_sets = {}
          glyphs.each do |g|
            ng = mapping.new_id(g)
            next if ng.nil? || ng > 0xffff

            class_id = class_of(cd, g)
            next if class_id >= set_count

            unless class_sets.key?(class_id)
              set_off = need16(data, 8 + (class_id * 2))
              rules = []
              if set_off != 0
                rule_count = need16(data, set_off)
                rule_count.times do |r|
                  rule_off = need16(data, set_off + 2 + (r * 2))
                  rule = set_off + rule_off
                  glyph_count = need16(data, rule)
                  subst_count = need16(data, rule + 2)
                  next if glyph_count.zero?

                  ok = true
                  (0...(glyph_count - 1)).each do |k|
                    c = need16(data, rule + 4 + (k * 2))
                    unless present[c]
                      ok = false
                      break
                    end
                  end
                  next unless ok

                  rec_base = rule + 4 + ((glyph_count - 1) * 2)
                  recs = bin
                  kept = rewrite_records(refs, data, rec_base, subst_count, recs)
                  return nil if kept.nil? || kept.zero?

                  class_bytes = read_bytes(data, rule + 4, rec_base - rule - 4)
                  return nil if class_bytes.nil?

                  rb = bin
                  p16(rb, glyph_count)
                  p16(rb, kept)
                  rb << class_bytes
                  rb << recs
                  rules << rb
                end
              end
              next if rules.empty?

              sb = bin
              p16(sb, rules.length)
              p = 2 + (rules.length * 2)
              offs = []
              rules.each do |r|
                offs << p16_limit(p)
                p += r.bytesize
              end
              offs.each { |o| p16(sb, o) }
              rules.each { |r| sb << r }
              class_sets[class_id] = sb
            end
            kept_cov << ng
          end
          return nil if kept_cov.empty?

          cov_bytes = write_coverage(kept_cov)
          cd_bytes = write_class_def(remap_class_def(cd, mapping))
          header_len = 8 + (set_count * 2)
          cov_pos = header_len
          cd_pos = cov_pos + cov_bytes.bytesize
          pos = cd_pos + cd_bytes.bytesize
          set_offs = Array.new(set_count, 0)
          class_sets.keys.sort.each do |class_id|
            sb = class_sets[class_id]
            set_offs[class_id] = p16_limit(pos)
            pos += sb.bytesize
          end
          out = bin
          p16(out, 2)
          p16(out, cov_pos)
          p16(out, cd_pos)
          p16(out, set_count)
          set_offs.each { |o| p16(out, o) }
          out << cov_bytes
          out << cd_bytes
          class_sets.keys.sort.each { |class_id| out << class_sets[class_id] }
          out
        rescue Abort
          nil
        end

        def subset_context_fmt3(data, mapping, refs)
          count = need16(data, 2)
          covs = []
          count.times do |i|
            off = need16(data, 4 + (i * 2))
            c = subset_coverage(data, off, mapping)
            return nil if c.nil?

            covs << c
          end
          rec_pos = 4 + (count * 2)
          subst_count = need16(data, rec_pos)
          recs = bin
          kept = rewrite_records(refs, data, rec_pos + 2, subst_count, recs)
          return nil if kept.nil? || kept.zero?

          header_len = rec_pos + 2 + (kept * 4)
          pos = header_len
          offs = covs.map do |c|
            o = p16_limit(pos)
            pos += c.bytesize
            o
          end
          out = bin
          p16(out, 3)
          p16(out, count)
          offs.each { |o| p16(out, o) }
          p16(out, kept)
          out << recs
          covs.each { |c| out << c }
          out
        rescue Abort
          nil
        end

        def subset_chain_context(data, mapping, refs)
          case need16(data, 0)
          when 1 then subset_chain_context_fmt1(data, mapping, refs)
          when 2 then subset_chain_context_fmt2(data, mapping, refs)
          when 3 then subset_chain_context_fmt3(data, mapping, refs)
          end
        rescue Abort
          nil
        end

        def subset_chain_context_fmt1(data, mapping, refs)
          cov_off = need16(data, 2)
          set_count = need16(data, 4)
          glyphs = read_coverage(data, cov_off)
          return nil if glyphs.nil?

          kept_cov = []
          sets = []
          glyphs.first(set_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil? || ng > 0xffff

            set_off = need16(data, 6 + (i * 2))
            rule_count = need16(data, set_off)
            rules = []
            rule_count.times do |r|
              rule = set_off + need16(data, set_off + 2 + (r * 2))
              p = rule
              bt_count = need16(data, p)
              p += 2
              bt = []
              ok = true
              bt_count.times do
                x = map_gid(mapping, need16(data, p))
                p += 2
                if x.nil?
                  ok = false
                  break
                end
                bt << x
              end
              next unless ok

              input_count = need16(data, p)
              p += 2
              next if input_count.zero?

              inputs = []
              (1...input_count).each do
                x = map_gid(mapping, need16(data, p))
                p += 2
                if x.nil?
                  ok = false
                  break
                end
                inputs << x
              end
              next unless ok

              lk_count = need16(data, p)
              p += 2
              lk = []
              lk_count.times do
                x = map_gid(mapping, need16(data, p))
                p += 2
                if x.nil?
                  ok = false
                  break
                end
                lk << x
              end
              next unless ok

              subst_count = need16(data, p)
              p += 2
              recs = bin
              kept = rewrite_records(refs, data, p, subst_count, recs)
              return nil if kept.nil? || kept.zero?

              rb = bin
              p16(rb, bt.length)
              bt.each { |x| p16(rb, x) }
              p16(rb, input_count)
              inputs.each { |x| p16(rb, x) }
              p16(rb, lk.length)
              lk.each { |x| p16(rb, x) }
              p16(rb, kept)
              rb << recs
              rules << rb
            end
            next if rules.empty?

            sb = bin
            p16(sb, rules.length)
            p = 2 + (rules.length * 2)
            offs = []
            rules.each do |r|
              offs << p16_limit(p)
              p += r.bytesize
            end
            offs.each { |o| p16(sb, o) }
            rules.each { |r| sb << r }
            kept_cov << ng
            sets << sb
          end
          return nil if kept_cov.empty?

          cov_bytes = write_coverage(kept_cov)
          cov_pos = 6 + (sets.length * 2)
          pos = cov_pos + cov_bytes.bytesize
          set_offs = []
          sets.each do |s|
            set_offs << p16_limit(pos)
            pos += s.bytesize
          end
          out = bin
          p16(out, 1)
          p16(out, cov_pos)
          p16(out, sets.length)
          set_offs.each { |o| p16(out, o) }
          out << cov_bytes
          sets.each { |s| out << s }
          out
        rescue Abort
          nil
        end

        def subset_chain_context_fmt2(data, mapping, refs)
          cov_off = need16(data, 2)
          bt_cd_off = need16(data, 4)
          in_cd_off = need16(data, 6)
          lk_cd_off = need16(data, 8)
          set_count = need16(data, 10)
          glyphs = read_coverage(data, cov_off)
          return nil if glyphs.nil?

          bt_cd = read_class_def(data, bt_cd_off)
          in_cd = read_class_def(data, in_cd_off)
          lk_cd = read_class_def(data, lk_cd_off)
          return nil if bt_cd.nil? || in_cd.nil? || lk_cd.nil?

          bt_present = present_classes(bt_cd, mapping)
          in_present = present_classes(in_cd, mapping)
          lk_present = present_classes(lk_cd, mapping)
          kept_cov = []
          class_sets = {}
          glyphs.each do |g|
            ng = mapping.new_id(g)
            next if ng.nil? || ng > 0xffff

            class_id = class_of(in_cd, g)
            next if class_id >= set_count

            unless class_sets.key?(class_id)
              set_off = need16(data, 12 + (class_id * 2))
              rules = []
              if set_off != 0
                rule_count = need16(data, set_off)
                rule_count.times do |r|
                  rule = set_off + need16(data, set_off + 2 + (r * 2))
                  p = rule
                  bt_count = need16(data, p)
                  p += 2
                  ok = true
                  bt_count.times do
                    c = need16(data, p)
                    p += 2
                    unless bt_present[c]
                      ok = false
                      break
                    end
                  end
                  next unless ok

                  input_count = need16(data, p)
                  p += 2
                  next if input_count.zero?

                  (1...input_count).each do
                    c = need16(data, p)
                    p += 2
                    unless in_present[c]
                      ok = false
                      break
                    end
                  end
                  next unless ok

                  lk_count = need16(data, p)
                  p += 2
                  lk_count.times do
                    c = need16(data, p)
                    p += 2
                    unless lk_present[c]
                      ok = false
                      break
                    end
                  end
                  next unless ok

                  subst_count = need16(data, p)
                  p += 2
                  recs = bin
                  kept = rewrite_records(refs, data, p, subst_count, recs)
                  return nil if kept.nil? || kept.zero?

                  prefix = read_bytes(data, rule, p - 2 - rule)
                  return nil if prefix.nil?

                  rb = bin
                  rb << prefix
                  p16(rb, kept)
                  rb << recs
                  rules << rb
                end
              end
              next if rules.empty?

              sb = bin
              p16(sb, rules.length)
              pos = 2 + (rules.length * 2)
              offs = []
              rules.each do |r|
                offs << p16_limit(pos)
                pos += r.bytesize
              end
              offs.each { |o| p16(sb, o) }
              rules.each { |r| sb << r }
              class_sets[class_id] = sb
            end
            kept_cov << ng
          end
          return nil if kept_cov.empty?

          cov_bytes = write_coverage(kept_cov)
          bt_bytes = write_class_def(remap_class_def(bt_cd, mapping))
          in_bytes = write_class_def(remap_class_def(in_cd, mapping))
          lk_bytes = write_class_def(remap_class_def(lk_cd, mapping))
          header_len = 12 + (set_count * 2)
          cov_pos = header_len
          bt_pos = cov_pos + cov_bytes.bytesize
          in_pos = bt_pos + bt_bytes.bytesize
          lk_pos = in_pos + in_bytes.bytesize
          pos = lk_pos + lk_bytes.bytesize
          set_offs = Array.new(set_count, 0)
          class_sets.keys.sort.each do |class_id|
            sb = class_sets[class_id]
            set_offs[class_id] = p16_limit(pos)
            pos += sb.bytesize
          end
          out = bin
          p16(out, 2)
          p16(out, cov_pos)
          p16(out, bt_pos)
          p16(out, in_pos)
          p16(out, lk_pos)
          p16(out, set_count)
          set_offs.each { |o| p16(out, o) }
          out << cov_bytes
          out << bt_bytes
          out << in_bytes
          out << lk_bytes
          class_sets.keys.sort.each { |class_id| out << class_sets[class_id] }
          out
        rescue Abort
          nil
        end

        def subset_chain_context_fmt3(data, mapping, refs)
          pos = 2
          groups = []
          3.times do
            count = need16(data, pos)
            pos += 2
            offs = Array.new(count) { |i| need16(data, pos + (i * 2)) }
            pos += count * 2
            bytes = []
            offs.each do |off|
              c = subset_coverage(data, off, mapping)
              return nil if c.nil?

              bytes << c
            end
            groups << bytes
          end
          subst_count = need16(data, pos)
          pos += 2
          recs = bin
          kept = rewrite_records(refs, data, pos, subst_count, recs)
          return nil if kept.nil? || kept.zero?

          out = bin
          p16(out, 3)
          header_len = 2 +
            2 + (groups[0].length * 2) +
            2 + (groups[1].length * 2) +
            2 + (groups[2].length * 2) +
            2 + (kept * 4)
          pos_out = header_len
          group_offsets = groups.map do |group|
            group.map do |b|
              o = p16_limit(pos_out)
              pos_out += b.bytesize
              o
            end
          end
          groups.each_with_index do |group, i|
            p16(out, group.length)
            group_offsets[i].each { |o| p16(out, o) }
          end
          p16(out, kept)
          out << recs
          groups.each { |group| group.each { |b| out << b } }
          out
        rescue Abort
          nil
        end

        def subset_reverse_chain_subst(data, mapping)
          return nil if need16(data, 0) != 1

          cov_off = need16(data, 2)
          cov = read_coverage(data, cov_off)
          return nil if cov.nil?

          pos = 4
          bt_count = need16(data, pos)
          pos += 2
          bt_covs = []
          bt_count.times do
            off = need16(data, pos)
            pos += 2
            c = subset_coverage(data, off, mapping)
            return nil if c.nil?

            bt_covs << c
          end
          lk_count = need16(data, pos)
          pos += 2
          lk_covs = []
          lk_count.times do
            off = need16(data, pos)
            pos += 2
            c = subset_coverage(data, off, mapping)
            return nil if c.nil?

            lk_covs << c
          end
          glyph_count = need16(data, pos)
          pos += 2
          kept_cov = []
          subs = []
          cov.first(glyph_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil? || ng > 0xffff

            target = need16(data, pos + (i * 2))
            nt = map_gid(mapping, target)
            next if nt.nil?

            kept_cov << ng
            subs << nt
          end
          return nil if kept_cov.empty?

          main_cov = write_coverage(kept_cov)
          header_len = 10 + (bt_covs.length * 2) + (lk_covs.length * 2) + (subs.length * 2)
          nxt = header_len
          main_pos = nxt
          nxt += main_cov.bytesize
          bt_offs = bt_covs.map do |c|
            o = p16_limit(nxt)
            nxt += c.bytesize
            o
          end
          lk_offs = lk_covs.map do |c|
            o = p16_limit(nxt)
            nxt += c.bytesize
            o
          end
          out = bin
          p16(out, 1)
          p16(out, main_pos)
          p16(out, bt_covs.length)
          bt_offs.each { |o| p16(out, o) }
          p16(out, lk_covs.length)
          lk_offs.each { |o| p16(out, o) }
          p16(out, subs.length)
          subs.each { |s| p16(out, s) }
          out << main_cov
          bt_covs.each { |c| out << c }
          lk_covs.each { |c| out << c }
          out
        rescue Abort
          nil
        end
        # ---------- GPOS builders ----------

        def value_size(format)
          (format & 0x00ff).to_s(2).count("1") * 2
        end

        def variation_index?(data, abs)
          opt16(data, abs + 4) == 0x8000
        end

        def read_device(data, abs)
          start = need16(data, abs)
          end_v = need16(data, abs + 2)
          format = need16(data, abs + 4)
          if format == 0x8000
            b = read_bytes(data, abs, 6)
            abort! if b.nil?
            return b
          end
          if format >= 1 && format <= 3
            abort! if end_v < start
            count = end_v - start + 1
            bits = if format == 1
                     2
                   else
                     (format == 2 ? 4 : 8)
                   end
            words = (count * bits + 15) / 16
            len = 6 + (words * 2)
            b = read_bytes(data, abs, len)
            abort! if b.nil?
            return b
          end
          nil
        end

        def new_device
          { tables: [], refs: [] }
        end

        def device_copy_value(dev, data, src_sub, value_format, src_off, out)
          p = src_off
          8.times do |bit|
            next if (value_format & (1 << bit)).zero?

            b = read_bytes(data, p, 2)
            abort! if b.nil?
            p += 2
            if bit < 4
              out << b
            else
              v = b.unpack1("n")
              if v.zero?
                out << "\0\0".b
              elsif variation_index?(data, src_sub + v)
                out << "\0\0".b
              else
                bytes = read_device(data, src_sub + v)
                abort! if bytes.nil?
                idx = dev[:tables].length
                dev[:tables] << bytes
                pos = out.bytesize
                out << "\0\0".b
                dev[:refs] << [pos, idx]
              end
            end
          end
        end

        def device_finish(dev, out)
          base = out.bytesize
          offs = dev[:tables].map do |t|
            abort! if base > 0xffff
            o = base
            base += t.bytesize
            o
          end
          dev[:refs].each do |pos, idx|
            out[pos, 2] = [offs[idx]].pack("n")
          end
          dev[:tables].each { |t| out << t }
          out
        end

        def copy_anchor(data, abs)
          case need16(data, abs)
          when 1
            read_bytes(data, abs, 6)
          when 2
            read_bytes(data, abs, 8)
          when 3
            out = read_bytes(data, abs, 10)
            abort! if out.nil?
            [6, 8].each do |field|
              off = need16(data, abs + field)
              next if off.zero?

              if variation_index?(data, abs + off)
                out[field, 2] = "\0\0".b
              else
                bytes = read_device(data, abs + off)
                abort! if bytes.nil?
                out[field, 2] = [out.bytesize].pack("n")
                out << bytes
              end
            end
            out
          end
        rescue Abort
          nil
        end

        def subset_pair_pos(data, mapping)
          case need16(data, 0)
          when 1 then subset_pair_pos_format1(data, mapping)
          when 2 then subset_pair_pos_format2(data, mapping)
          end
        rescue Abort
          nil
        end

        def subset_pair_pos_format1(data, mapping)
          glyphs = read_coverage(data, need16(data, 2))
          return nil if glyphs.nil?

          vf1 = need16(data, 4)
          vf2 = need16(data, 6)
          count = need16(data, 8)
          size1 = value_size(vf1)
          size2 = value_size(vf2)
          entries = []
          glyphs.first(count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil? || ng > 0xffff

            set_off = need16(data, 10 + (i * 2))
            rec_count = need16(data, set_off)
            recs = []
            p = set_off + 2
            rec_count.times do
              second = need16(data, p)
              p += 2
              v1 = p
              p += size1
              v2 = p
              p += size2
              ns = map_gid(mapping, second)
              recs << [ns, v1, v2] if ns
            end
            entries << [ng, recs] unless recs.empty?
          end
          return nil if entries.empty?

          cov = entries.map { |g, _| g }
          cov_bytes = write_coverage(cov)
          cov_pos = 10 + (entries.length * 2)
          offsets = []
          pos = cov_pos + cov_bytes.bytesize
          entries.map(&:last).each do |recs|
            offsets << p16_limit(pos)
            pos += 2 + (recs.length * (2 + size1 + size2))
          end
          out = bin
          p16(out, 1)
          p16(out, cov_pos)
          p16(out, vf1)
          p16(out, vf2)
          p16(out, entries.length)
          offsets.each { |off| p16(out, off) }
          out << cov_bytes
          dev = new_device
          entries.map(&:last).each do |recs|
            p16(out, recs.length)
            recs.each do |ns, v1, v2|
              p16(out, ns)
              device_copy_value(dev, data, 0, vf1, v1, out)
              device_copy_value(dev, data, 0, vf2, v2, out)
            end
          end
          device_finish(dev, out)
          out
        rescue Abort
          nil
        end

        def subset_pair_pos_format2(data, mapping)
          glyphs = read_coverage(data, need16(data, 2))
          return nil if glyphs.nil?

          vf1 = need16(data, 4)
          vf2 = need16(data, 6)
          cd1 = read_class_def(data, need16(data, 8))
          cd2 = read_class_def(data, need16(data, 10))
          return nil if cd1.nil? || cd2.nil?

          c1_count = need16(data, 12)
          c2_count = need16(data, 14)
          retained = mapping.old_ids.select { |g| g <= 0xffff }
          cov_old = []
          cov_new = []
          glyphs.each do |g|
            ng = mapping.new_id(g)
            next if ng.nil?

            cov_old << g
            cov_new << ng
          end
          return nil if cov_old.empty?

          c1 = ->(g) { cd1[g] || 0 }
          c2 = ->(g) { cd2[g] || 0 }
          used1 = cov_old.map { |g| c1.call(g) }.uniq.sort
          used2 = retained.map { |g| c2.call(g) }.uniq.sort
          map1 = used1.each_with_index.to_h { |o, n| [o, n] }
          map2 = used2.each_with_index.to_h { |o, n| [o, n] }
          cell = value_size(vf1) + value_size(vf2)
          matrix_start = 16
          return nil if data.bytesize < matrix_start + (c1_count * c2_count * cell)

          new_cd1 = {}
          cov_old.each_with_index do |old, idx|
            nc = map1[c1.call(old)]
            new_cd1[cov_new[idx]] = nc if nc
          end
          new_cd2 = {}
          retained.each do |g|
            new_g = mapping.new_id(g)
            next if new_g.nil?

            nc = map2[c2.call(g)]
            new_cd2[new_g] = nc if nc
          end
          cov_bytes = write_coverage(cov_new)
          cd1_bytes = write_class_def(new_cd1)
          cd2_bytes = write_class_def(new_cd2)
          size1 = value_size(vf1)
          n1 = map1.keys.length
          n2 = map2.keys.length
          cov_pos = 16 + (n1 * n2 * cell)
          cd1_pos = cov_pos + cov_bytes.bytesize
          cd2_pos = cd1_pos + cd1_bytes.bytesize
          out = bin
          p16(out, 2)
          p16(out, cov_pos)
          p16(out, vf1)
          p16(out, vf2)
          p16(out, cd1_pos)
          p16(out, cd2_pos)
          p16(out, n1)
          p16(out, n2)
          dev = new_device
          map1.keys.sort.each do |old1|
            return nil if old1 >= c1_count

            map2.keys.sort.each do |old2|
              return nil if old2 >= c2_count

              src = matrix_start + (((old1 * c2_count) + old2) * cell)
              device_copy_value(dev, data, 0, vf1, src, out)
              device_copy_value(dev, data, 0, vf2, src + size1, out)
            end
          end
          out << cov_bytes
          out << cd1_bytes
          out << cd2_bytes
          device_finish(dev, out)
          out
        rescue Abort
          nil
        end

        def subset_mark_base(data, mapping)
          return nil if need16(data, 0) != 1

          mark_cov = read_coverage(data, need16(data, 2))
          base_cov = read_coverage(data, need16(data, 4))
          return nil if mark_cov.nil? || base_cov.nil?

          class_count = need16(data, 6)
          mark_arr = need16(data, 8)
          base_arr = need16(data, 10)
          mark_count = need16(data, mark_arr)
          base_count = need16(data, base_arr)
          new_mark_cov = []
          mark_records = []
          mark_cov.first(mark_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            rec = mark_arr + 2 + (i * 4)
            cls = need16(data, rec)
            off = need16(data, rec + 2)
            anchor = off.zero? ? bin : copy_anchor(data, mark_arr + off)
            abort! if anchor.nil?
            new_mark_cov << ng
            mark_records << [cls, anchor]
          end
          new_base_cov = []
          base_rows = []
          base_cov.first(base_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            rec = base_arr + 2 + (i * class_count * 2)
            anchors = Array.new(class_count) do |c|
              off = need16(data, rec + (c * 2))
              if off.zero?
                bin
              else
                a = copy_anchor(data, base_arr + off)
                abort! if a.nil?
                a
              end
            end
            new_base_cov << ng
            base_rows << anchors
          end
          return nil if new_mark_cov.empty? || new_base_cov.empty?

          mark_cov_bytes = write_coverage(new_mark_cov)
          base_cov_bytes = write_coverage(new_base_cov)
          mark_body = bin
          mark_offsets = []
          p = 2 + (mark_records.length * 4)
          mark_records.map(&:last).each do |anchor|
            if anchor.empty?
              mark_offsets << 0
            else
              mark_offsets << p16_limit(p)
              p += anchor.bytesize
              mark_body << anchor
            end
          end
          mark_array = bin
          p16(mark_array, mark_records.length)
          mark_records.each_with_index do |(cls, _), i|
            p16(mark_array, cls)
            p16(mark_array, mark_offsets[i])
          end
          mark_array << mark_body
          base_body = bin
          base_rows_offs = []
          p = 2 + (base_rows.length * class_count * 2)
          base_rows.each do |row|
            offs = []
            row.each do |a|
              if a.empty?
                offs << 0
              else
                offs << p16_limit(p)
                p += a.bytesize
                base_body << a
              end
            end
            base_rows_offs << offs
          end
          base_array = bin
          p16(base_array, base_rows.length)
          base_rows_offs.each { |row| row.each { |off| p16(base_array, off) } }
          base_array << base_body
          mark_cov_pos = 12
          base_cov_pos = mark_cov_pos + mark_cov_bytes.bytesize
          mark_arr_pos = base_cov_pos + base_cov_bytes.bytesize
          base_arr_pos = mark_arr_pos + mark_array.bytesize
          out = bin
          p16(out, 1)
          p16(out, mark_cov_pos)
          p16(out, base_cov_pos)
          p16(out, class_count)
          p16(out, mark_arr_pos)
          p16(out, base_arr_pos)
          out << mark_cov_bytes
          out << base_cov_bytes
          out << mark_array
          out << base_array
          out
        rescue Abort
          nil
        end

        def subset_mark_mark(data, mapping)
          return nil if need16(data, 0) != 1

          m1_cov = read_coverage(data, need16(data, 2))
          m2_cov = read_coverage(data, need16(data, 4))
          return nil if m1_cov.nil? || m2_cov.nil?

          class_count = need16(data, 6)
          m1_arr = need16(data, 8)
          m2_arr = need16(data, 10)
          m1_count = need16(data, m1_arr)
          m2_count = need16(data, m2_arr)
          new_m1_cov = []
          m1_records = []
          m1_cov.first(m1_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            rec = m1_arr + 2 + (i * 4)
            cls = need16(data, rec)
            off = need16(data, rec + 2)
            anchor = off.zero? ? bin : copy_anchor(data, m1_arr + off)
            abort! if anchor.nil?
            new_m1_cov << ng
            m1_records << [cls, anchor]
          end
          new_m2_cov = []
          m2_rows = []
          m2_cov.first(m2_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            rec = m2_arr + 2 + (i * class_count * 2)
            anchors = Array.new(class_count) do |c|
              off = need16(data, rec + (c * 2))
              if off.zero?
                bin
              else
                a = copy_anchor(data, m2_arr + off)
                abort! if a.nil?
                a
              end
            end
            new_m2_cov << ng
            m2_rows << anchors
          end
          return nil if new_m1_cov.empty? || new_m2_cov.empty?

          m1_cov_bytes = write_coverage(new_m1_cov)
          m2_cov_bytes = write_coverage(new_m2_cov)
          m1_body = bin
          m1_offs = []
          p = 2 + (m1_records.length * 4)
          m1_records.map(&:last).each do |anchor|
            if anchor.empty?
              m1_offs << 0
            else
              m1_offs << p16_limit(p)
              p += anchor.bytesize
              m1_body << anchor
            end
          end
          m1_array = bin
          p16(m1_array, m1_records.length)
          m1_records.each_with_index do |(cls, _), i|
            p16(m1_array, cls)
            p16(m1_array, m1_offs[i])
          end
          m1_array << m1_body
          m2_body = bin
          m2_offs = []
          p = 2 + (m2_rows.length * class_count * 2)
          m2_rows.each do |row|
            offs = []
            row.each do |a|
              if a.empty?
                offs << 0
              else
                offs << p16_limit(p)
                p += a.bytesize
                m2_body << a
              end
            end
            m2_offs << offs
          end
          m2_array = bin
          p16(m2_array, m2_rows.length)
          m2_offs.each { |row| row.each { |off| p16(m2_array, off) } }
          m2_array << m2_body
          m1_cov_pos = 12
          m2_cov_pos = m1_cov_pos + m1_cov_bytes.bytesize
          m1_arr_pos = m2_cov_pos + m2_cov_bytes.bytesize
          m2_arr_pos = m1_arr_pos + m1_array.bytesize
          out = bin
          p16(out, 1)
          p16(out, m1_cov_pos)
          p16(out, m2_cov_pos)
          p16(out, class_count)
          p16(out, m1_arr_pos)
          p16(out, m2_arr_pos)
          out << m1_cov_bytes
          out << m2_cov_bytes
          out << m1_array
          out << m2_array
          out
        rescue Abort
          nil
        end

        def subset_single_pos(data, mapping)
          fmt = need16(data, 0)
          glyphs = read_coverage(data, need16(data, 2))
          return nil if glyphs.nil?

          vf = need16(data, 4)
          size = value_size(vf)
          case fmt
          when 1
            cov = glyphs.filter_map { |g| mapping.new_id(g) }
            return nil if cov.empty?

            cov_bytes = write_coverage(cov)
            cov_pos = 6 + size
            out = bin
            p16(out, 1)
            p16(out, cov_pos)
            p16(out, vf)
            dev = new_device
            device_copy_value(dev, data, 0, vf, 6, out)
            out << cov_bytes
            device_finish(dev, out)
            out
          when 2
            count = need16(data, 6)
            kept_cov = []
            srcs = []
            glyphs.first(count).each_with_index do |g, i|
              ng = mapping.new_id(g)
              next if ng.nil?

              kept_cov << ng
              srcs << 8 + (i * size)
            end
            return nil if kept_cov.empty?

            cov_bytes = write_coverage(kept_cov)
            cov_pos = 8 + (srcs.length * size)
            out = bin
            p16(out, 2)
            p16(out, cov_pos)
            p16(out, vf)
            p16(out, srcs.length)
            dev = new_device
            srcs.each { |s| device_copy_value(dev, data, 0, vf, s, out) }
            out << cov_bytes
            device_finish(dev, out)
            out
          end
        rescue Abort
          nil
        end

        def subset_cursive_pos(data, mapping)
          return nil if need16(data, 0) != 1

          glyphs = read_coverage(data, need16(data, 2))
          return nil if glyphs.nil?

          count = need16(data, 4)
          entries = []
          glyphs.first(count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            rec = 6 + (i * 4)
            entry = need16(data, rec)
            exit_v = need16(data, rec + 2)
            entries << [ng, entry, exit_v]
          end
          return nil if entries.empty?

          cov = entries.map { |g, _, _| g }
          cov_bytes = write_coverage(cov)
          cov_pos = 6 + (entries.length * 4)
          pos = cov_pos + cov_bytes.bytesize
          rec_offsets = []
          anchors = []
          entries.each do |_, entry, exit_v|
            pair = []
            [entry, exit_v].each do |off|
              if off.zero?
                pair << 0
              else
                a = copy_anchor(data, off)
                abort! if a.nil?
                pair << p16_limit(pos)
                pos += a.bytesize
                anchors << a
              end
            end
            rec_offsets << pair
          end
          out = bin
          p16(out, 1)
          p16(out, cov_pos)
          p16(out, entries.length)
          rec_offsets.each do |pair|
            p16(out, pair[0])
            p16(out, pair[1])
          end
          out << cov_bytes
          anchors.each { |a| out << a }
          out
        rescue Abort
          nil
        end

        def subset_mark_lig(data, mapping)
          return nil if need16(data, 0) != 1

          mark_cov = read_coverage(data, need16(data, 2))
          lig_cov = read_coverage(data, need16(data, 4))
          return nil if mark_cov.nil? || lig_cov.nil?

          class_count = need16(data, 6)
          mark_arr = need16(data, 8)
          lig_arr = need16(data, 10)
          mark_count = need16(data, mark_arr)
          lig_count = need16(data, lig_arr)
          new_mark_cov = []
          mark_records = []
          mark_cov.first(mark_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            rec = mark_arr + 2 + (i * 4)
            cls = need16(data, rec)
            off = need16(data, rec + 2)
            anchor = off.zero? ? bin : copy_anchor(data, mark_arr + off)
            abort! if anchor.nil?
            new_mark_cov << ng
            mark_records << [cls, anchor]
          end
          new_lig_cov = []
          lig_components = []
          lig_cov.first(lig_count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil?

            attach_off = need16(data, lig_arr + 2 + (i * 2))
            attach_abs = lig_arr + attach_off
            comp_count = need16(data, attach_abs)
            rows = Array.new(comp_count) do |c|
              Array.new(class_count) do |cl|
                off = need16(data, attach_abs + 2 + (((c * class_count) + cl) * 2))
                if off.zero?
                  bin
                else
                  a = copy_anchor(data, attach_abs + off)
                  abort! if a.nil?
                  a
                end
              end
            end
            new_lig_cov << ng
            lig_components << rows
          end
          return nil if new_mark_cov.empty? || new_lig_cov.empty?

          mark_cov_bytes = write_coverage(new_mark_cov)
          lig_cov_bytes = write_coverage(new_lig_cov)
          mark_body = bin
          mark_offs = []
          p = 2 + (mark_records.length * 4)
          mark_records.map(&:last).each do |anchor|
            if anchor.empty?
              mark_offs << 0
            else
              mark_offs << p16_limit(p)
              p += anchor.bytesize
              mark_body << anchor
            end
          end
          mark_array = bin
          p16(mark_array, mark_records.length)
          mark_records.each_with_index do |(cls, _), i|
            p16(mark_array, cls)
            p16(mark_array, mark_offs[i])
          end
          mark_array << mark_body
          attach_blobs = []
          lig_components.each do |rows|
            body = bin
            offs = []
            p = 2 + (rows.length * class_count * 2)
            rows.each do |row|
              row_offs = []
              row.each do |a|
                if a.empty?
                  row_offs << 0
                else
                  row_offs << p16_limit(p)
                  p += a.bytesize
                  body << a
                end
              end
              offs << row_offs
            end
            att = bin
            p16(att, rows.length)
            offs.each { |row_offs| row_offs.each { |o| p16(att, o) } }
            att << body
            attach_blobs << att
          end
          lig_array = bin
          p16(lig_array, attach_blobs.length)
          p = 2 + (attach_blobs.length * 2)
          attach_offs = []
          attach_blobs.each do |b|
            attach_offs << p16_limit(p)
            p += b.bytesize
          end
          attach_offs.each { |o| p16(lig_array, o) }
          attach_blobs.each { |b| lig_array << b }
          mark_cov_pos = 12
          lig_cov_pos = mark_cov_pos + mark_cov_bytes.bytesize
          mark_arr_pos = lig_cov_pos + lig_cov_bytes.bytesize
          lig_arr_pos = mark_arr_pos + mark_array.bytesize
          out = bin
          p16(out, 1)
          p16(out, mark_cov_pos)
          p16(out, lig_cov_pos)
          p16(out, class_count)
          p16(out, mark_arr_pos)
          p16(out, lig_arr_pos)
          out << mark_cov_bytes
          out << lig_cov_bytes
          out << mark_array
          out << lig_array
          out
        rescue Abort
          nil
        end
        # ---------- GDEF builders ----------

        def subset_attach_list(data, off, mapping)
          cov_off = need16(data, off)
          count = need16(data, off + 2)
          glyphs = read_coverage(data, off + cov_off)
          return nil if glyphs.nil?

          kept_cov = []
          points = []
          glyphs.first(count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil? || ng > 0xffff

            pt_off = need16(data, off + 4 + (i * 2))
            pt = off + pt_off
            pcount = need16(data, pt)
            pbytes = bin
            p16(pbytes, pcount)
            pcount.times { |k| p16(pbytes, need16(data, pt + 2 + (k * 2))) }
            kept_cov << ng
            points << pbytes
          end
          return nil if kept_cov.empty?

          cov_bytes = write_coverage(kept_cov)
          cov_pos = 4 + (kept_cov.length * 2)
          pos = cov_pos + cov_bytes.bytesize
          offs = []
          points.each do |b|
            offs << p16_limit(pos)
            pos += b.bytesize
          end
          out = bin
          p16(out, cov_pos)
          p16(out, kept_cov.length)
          offs.each { |o| p16(out, o) }
          out << cov_bytes
          points.each { |b| out << b }
          out
        rescue Abort
          nil
        end

        def subset_lig_caret_list(data, off, mapping)
          cov_off = need16(data, off)
          count = need16(data, off + 2)
          glyphs = read_coverage(data, off + cov_off)
          return nil if glyphs.nil?

          kept_cov = []
          ligs = []
          glyphs.first(count).each_with_index do |g, i|
            ng = mapping.new_id(g)
            next if ng.nil? || ng > 0xffff

            lg_off = need16(data, off + 4 + (i * 2))
            lg = off + lg_off
            caret_count = need16(data, lg)
            caret_blobs = []
            caret_count.times do |k|
              cv_off = need16(data, lg + 2 + (k * 2))
              cv = lg + cv_off
              case need16(data, cv)
              when 1, 2
                b = read_bytes(data, cv, 4)
                return nil if b.nil?

                caret_blobs << b
              when 3
                b = read_bytes(data, cv, 6)
                return nil if b.nil?

                dv_off = need16(data, cv + 4)
                if dv_off.zero? || variation_index?(data, cv + dv_off)
                  fmt1 = bin
                  p16(fmt1, 1)
                  fmt1 << b.byteslice(2, 2)
                  caret_blobs << fmt1
                else
                  bytes = read_device(data, cv + dv_off)
                  return nil if bytes.nil?

                  new_off = b.bytesize
                  return nil if new_off > 0xffff

                  b[4, 2] = [new_off].pack("n")
                  b << bytes
                  caret_blobs << b
                end
              else
                return nil
              end
            end
            lgb = bin
            p16(lgb, caret_blobs.length)
            p = 2 + (caret_blobs.length * 2)
            coffs = []
            caret_blobs.each do |cb|
              coffs << p16_limit(p)
              p += cb.bytesize
            end
            coffs.each { |o| p16(lgb, o) }
            caret_blobs.each { |cb| lgb << cb }
            kept_cov << ng
            ligs << lgb
          end
          return nil if kept_cov.empty?

          cov_bytes = write_coverage(kept_cov)
          cov_pos = 4 + (kept_cov.length * 2)
          pos = cov_pos + cov_bytes.bytesize
          offs = []
          ligs.each do |lg|
            offs << p16_limit(pos)
            pos += lg.bytesize
          end
          out = bin
          p16(out, cov_pos)
          p16(out, kept_cov.length)
          offs.each { |o| p16(out, o) }
          out << cov_bytes
          ligs.each { |lg| out << lg }
          out
        rescue Abort
          nil
        end

        def remap_gdef_classes(data, off, mapping)
          old = read_class_def(data, off)
          return nil if old.nil?

          new_map = {}
          mapping.old_ids.each do |g|
            abort! if g > 0xffff
            ng = mapping.new_id(g)
            next if ng.nil?

            c = old[g]
            new_map[ng] = c unless c.nil?
          end
          new_map
        rescue Abort
          nil
        end

        def subset_gdef(data, mapping)
          return nil if data.bytesize < 12

          version = need32(data, 0)
          class_off = need16(data, 4)
          attach_list_off = need16(data, 6)
          lig_caret_off = need16(data, 8)
          mark_attach_off = need16(data, 10)
          mark_sets_off = version >= 0x0001_0002 ? need16(data, 12) : 0
          classes = class_off.zero? ? nil : remap_gdef_classes(data, class_off, mapping)
          mark_attach = mark_attach_off.zero? ? nil : remap_gdef_classes(data, mark_attach_off, mapping)
          mark_sets = if version >= 0x0001_0002 && mark_sets_off != 0
                        return nil if need16(data, mark_sets_off) != 1

                        count = need16(data, mark_sets_off + 2)
                        sets = []
                        count.times do |i|
                          cov_off = need32(data, mark_sets_off + 4 + (i * 4)) + mark_sets_off
                          glyphs = read_coverage(data, cov_off)
                          return nil if glyphs.nil?

                          new_glyphs = glyphs.filter_map { |g| mapping.new_id(g) }
                          sets << write_coverage(new_glyphs)
                        end
                        sets
                      end
          # The layout subsetter is web-only and the web profile has no fvar;
          # drop the ItemVariationStore along with the VariationIndex devices.
          item_store = nil
          attach_list = attach_list_off.zero? ? nil : subset_attach_list(data, attach_list_off, mapping)
          lig_caret = lig_caret_off.zero? ? nil : subset_lig_caret_list(data, lig_caret_off, mapping)
          build_gdef(classes, mark_attach, mark_sets, item_store, attach_list, lig_caret)
        rescue Abort
          nil
        end

        def build_gdef(classes, mark_attach, mark_sets, item_store, attach_list, lig_caret)
          class_bytes = classes ? write_class_def(classes) : nil
          attach_bytes = mark_attach ? write_class_def(mark_attach) : nil
          use_v13 = !item_store.nil?
          use_v12 = use_v13 || !mark_sets.nil?
          header_len = if use_v13
                         18
                       elsif use_v12
                         14
                       else
                         12
                       end
          pos = header_len
          class_pos = if class_bytes
                        (at = pos
                         pos += class_bytes.bytesize
                         at)
                      end
          attach_pos = if attach_bytes
                         (at = pos
                          pos += attach_bytes.bytesize
                          at)
                       end
          attach_list_pos = if attach_list
                              (at = pos
                               pos += attach_list.bytesize
                               at)
                            end
          lig_caret_pos = if lig_caret
                            (at = pos
                             pos += lig_caret.bytesize
                             at)
                          end
          mark_sets_pos = if mark_sets
                            at = pos
                            block_len = 4 + (mark_sets.length * 4)
                            mark_sets.each { |s| block_len += s.bytesize }
                            pos += block_len
                            at
                          end
          item_pos = if item_store
                       (at = pos
                        pos + item_store.bytesize
                        at)
                     end
          version = if use_v13
                      0x0001_0003
                    elsif use_v12
                      0x0001_0002
                    else
                      0x0001_0000
                    end
          out = bin
          p32(out, version)
          p16(out, (class_pos || 0) & 0xffff)
          p16(out, (attach_list_pos || 0) & 0xffff)
          p16(out, (lig_caret_pos || 0) & 0xffff)
          p16(out, (attach_pos || 0) & 0xffff)
          p16(out, (mark_sets_pos || 0) & 0xffff) if use_v12
          if use_v13
            abort! if item_pos.nil? || item_pos > 0xffffffff
            p32(out, item_pos || 0)
          end
          out << class_bytes if class_bytes
          out << attach_bytes if attach_bytes
          out << attach_list if attach_list
          out << lig_caret if lig_caret
          if mark_sets
            body = bin
            offsets = []
            p = 4 + (mark_sets.length * 4)
            mark_sets.each do |s|
              offsets << p
              p += s.bytesize
              body << s
            end
            p16(out, 1)
            p16(out, mark_sets.length)
            offsets.each { |off| p32(out, off) }
            out << body
          end
          out << item_store if item_store
          out
        rescue Abort
          nil
        end

        def subset_post_v3(data)
          out = bin
          p32(out, 0x0003_0000)
          out << if data.bytesize >= 32
                   data.byteslice(4, 28)
                 else
                   ("\0" * 28)
                 end
          out
        end

        def subset_name(data, keep_ids = [])
          return data.dup if data.bytesize < 6

          format = opt16(data, 0) || 1
          return data.dup if format != 0

          count = opt16(data, 2) || 0
          storage_start = opt16(data, 4) || 0
          return data.dup if 6 + (count * 12) > data.bytesize || storage_start > data.bytesize

          storage = slice(data, storage_start)
          records = []
          strings = bin
          count.times do |i|
            rec = read_bytes(data, 6 + (i * 12), 12)
            next if rec.nil?

            name_id = rec.byteslice(6, 2).unpack1("n")
            next if name_id > 6 && !keep_ids.include?(name_id)

            len = rec.byteslice(8, 2).unpack1("n")
            off = rec.byteslice(10, 2).unpack1("n")
            next if off + len > storage.bytesize

            raw = storage.byteslice(off, len)
            new_rec = rec.dup
            new_off = strings.bytesize <= 0xffff ? strings.bytesize : 0
            new_rec[10, 2] = [new_off].pack("n")
            records << new_rec
            strings << raw
          end
          out = bin
          p16(out, 0)
          p16(out, records.length)
          p16(out, (6 + (records.length * 12)) & 0xffff)
          records.each { |r| out << r }
          out << strings
          out
        end
        # ---------- GSUB glyph closure ----------

        def closure_accepted?(glyph, targets, glyphs)
          glyphs[glyph] && (targets.nil? || targets[glyph])
        end

        def closure_retained_classes(class_def, glyphs)
          out = {}
          glyphs.each_key { |glyph| out[class_of(class_def, glyph)] = true }
          out
        end

        def closure_retained_in_class(class_def, glyphs, cls)
          glyphs.keys.select { |glyph| class_of(class_def, glyph) == cls }.sort
        end

        def parse_gsub_reader(data)
          return nil if data.bytesize < 10

          lookup_off = opt16(data, 8)
          return nil if lookup_off.nil? || lookup_off >= data.bytesize

          count = opt16(data, lookup_off)
          return nil if count.nil?

          lookups = []
          count.times do |i|
            off = opt16(data, lookup_off + 2 + (i * 2))
            return nil if off.nil?

            lookups << (lookup_off + off)
          end
          { data: data, lookups: lookups }
        end

        def close_on(reader, lookup_idx, targets, glyphs, depth)
          return if depth > 8

          data = reader[:data]
          abs = reader[:lookups][lookup_idx]
          return if abs.nil?

          lookup_type = opt16(data, abs)
          return if lookup_type.nil?

          sub_count = opt16(data, abs + 4)
          return if sub_count.nil?

          sub_count.times do |i|
            off = opt16(data, abs + 6 + (i * 2))
            return if off.nil?

            close_subtable(reader, lookup_type, abs + off, targets, glyphs, depth)
          end
        end

        def close_subtable(reader, lookup_type, abs, targets, glyphs, depth)
          data = reader[:data]
          if lookup_type == 7
            if opt16(data, abs) == 1
              inner_type = opt16(data, abs + 2)
              ext_off = opt32(data, abs + 4)
              close_subtable(reader, inner_type, abs + ext_off, targets, glyphs, depth) if inner_type && ext_off
            end
            return
          end
          case lookup_type
          when 1 then close_single(reader, abs, targets, glyphs)
          when 2 then close_multiple(reader, abs, targets, glyphs)
          when 3 then close_alternate(reader, abs, targets, glyphs)
          when 4 then close_ligature(reader, abs, targets, glyphs)
          when 5 then close_context(reader, abs, targets, glyphs, depth)
          when 6 then close_chain_context(reader, abs, targets, glyphs, depth)
          when 8 then close_reverse_chain(reader, abs, targets, glyphs)
          end
        end

        def close_single(reader, abs, targets, glyphs)
          data = reader[:data]
          fmt = opt16(data, abs)
          cov_off = opt16(data, abs + 2)
          return if fmt.nil? || cov_off.nil?

          cov = read_coverage(data, abs + cov_off)
          return if cov.nil?

          additions = []
          case fmt
          when 1
            delta = opt16(data, abs + 4)
            return if delta.nil?

            delta -= 0x10000 if delta >= 0x8000
            cov.each do |g|
              additions << ((g + delta) & 0xffff) if closure_accepted?(g, targets, glyphs)
            end
          when 2
            count = opt16(data, abs + 4)
            return if count.nil?

            cov.first(count).each_with_index do |g, i|
              sub = opt16(data, abs + 6 + (i * 2))
              additions << sub if sub && closure_accepted?(g, targets, glyphs)
            end
          end
          additions.each { |g| glyphs[g] = true }
        end

        def close_multiple(reader, abs, targets, glyphs)
          data = reader[:data]
          return if opt16(data, abs) != 1

          cov_off = opt16(data, abs + 2)
          count = opt16(data, abs + 4)
          return if cov_off.nil? || count.nil?

          cov = read_coverage(data, abs + cov_off)
          return if cov.nil?

          cov.first(count).each_with_index do |g, i|
            seq_off = opt16(data, abs + 6 + (i * 2))
            return if seq_off.nil?
            next unless closure_accepted?(g, targets, glyphs)

            seq = read_u16_array(data, abs + seq_off)
            seq&.each { |x| glyphs[x] = true }
          end
        end

        def close_alternate(reader, abs, targets, glyphs)
          data = reader[:data]
          return if opt16(data, abs) != 1

          cov_off = opt16(data, abs + 2)
          count = opt16(data, abs + 4)
          return if cov_off.nil? || count.nil?

          cov = read_coverage(data, abs + cov_off)
          return if cov.nil?

          cov.first(count).each_with_index do |g, i|
            set_off = opt16(data, abs + 6 + (i * 2))
            return if set_off.nil?
            next unless closure_accepted?(g, targets, glyphs)

            alts = read_u16_array(data, abs + set_off)
            alts&.each { |x| glyphs[x] = true }
          end
        end

        def close_ligature(reader, abs, targets, glyphs)
          data = reader[:data]
          return if opt16(data, abs) != 1

          cov_off = opt16(data, abs + 2)
          set_count = opt16(data, abs + 4)
          return if cov_off.nil? || set_count.nil?

          cov = read_coverage(data, abs + cov_off)
          return if cov.nil?

          additions = []
          cov.first(set_count).each_with_index do |g, i|
            next unless closure_accepted?(g, targets, glyphs)

            set_off = opt16(data, abs + 6 + (i * 2))
            return if set_off.nil?

            set_abs = abs + set_off
            lig_count = opt16(data, set_abs)
            return if lig_count.nil?

            lig_count.times do |j|
              lig_off = opt16(data, set_abs + 2 + (j * 2))
              return if lig_off.nil?

              lig_abs = set_abs + lig_off
              lig = opt16(data, lig_abs)
              comp_count = opt16(data, lig_abs + 2)
              return if lig.nil? || comp_count.nil?

              ok = comp_count >= 1
              (1...comp_count).each do |k|
                c = opt16(data, lig_abs + 4 + ((k - 1) * 2))
                if c.nil? || !glyphs[c]
                  ok = false
                  break
                end
              end
              additions << lig if ok
            end
          end
          additions.each { |g| glyphs[g] = true }
        end

        def close_context(reader, abs, targets, glyphs, depth)
          data = reader[:data]
          case opt16(data, abs)
          when 1 then close_context_format1(reader, abs, targets, glyphs, depth)
          when 2 then close_context_format2(reader, abs, targets, glyphs, depth)
          when 3 then close_context_format3(reader, abs, targets, glyphs, depth)
          end
        end

        def close_context_format1(reader, abs, targets, glyphs, depth)
          data = reader[:data]
          cov_off = opt16(data, abs + 2)
          set_count = opt16(data, abs + 4)
          return nil if cov_off.nil? || set_count.nil?

          cov = read_coverage(data, abs + cov_off)
          return nil if cov.nil?

          cov.first(set_count).each_with_index do |g, i|
            next unless closure_accepted?(g, targets, glyphs)

            set_off = opt16(data, abs + 6 + (i * 2))
            return nil if set_off.nil?

            set_abs = abs + set_off
            rule_count = opt16(data, set_abs)
            return nil if rule_count.nil?

            rule_count.times do |r|
              rule_off = opt16(data, set_abs + 2 + (r * 2))
              return nil if rule_off.nil?

              rule = set_abs + rule_off
              glyph_count = opt16(data, rule)
              subst_count = opt16(data, rule + 2)
              return nil if glyph_count.nil? || subst_count.nil?
              next if glyph_count.zero?

              inputs = [[g]]
              ok = true
              (1...glyph_count).each do |k|
                x = opt16(data, rule + 4 + ((k - 1) * 2))
                if x.nil? || !glyphs[x]
                  ok = false
                  break
                end
                inputs << [x]
              end
              next unless ok

              rec_base = rule + 4 + ((glyph_count - 1) * 2)
              apply_records(reader, rec_base, subst_count, inputs, glyphs, depth)
            end
          end
          true
        end

        def close_context_format2(reader, abs, targets, glyphs, depth)
          data = reader[:data]
          cov_off = opt16(data, abs + 2)
          cd_off = opt16(data, abs + 4)
          set_count = opt16(data, abs + 6)
          return nil if cov_off.nil? || cd_off.nil? || set_count.nil?

          cov = read_coverage(data, abs + cov_off)
          cd = read_class_def(data, abs + cd_off)
          return nil if cov.nil? || cd.nil?

          present = closure_retained_classes(cd, glyphs)
          cov.each do |g|
            next unless closure_accepted?(g, targets, glyphs)

            cls = class_of(cd, g)
            next if cls >= set_count

            set_off = opt16(data, abs + 8 + (cls * 2))
            next if set_off.nil? || set_off.zero?

            set_abs = abs + set_off
            rule_count = opt16(data, set_abs)
            return nil if rule_count.nil?

            rule_count.times do |r|
              rule_off = opt16(data, set_abs + 2 + (r * 2))
              return nil if rule_off.nil?

              rule = set_abs + rule_off
              glyph_count = opt16(data, rule)
              subst_count = opt16(data, rule + 2)
              return nil if glyph_count.nil? || subst_count.nil?
              next if glyph_count.zero?

              inputs = [[g]]
              ok = true
              (1...glyph_count).each do |k|
                cid = opt16(data, rule + 4 + ((k - 1) * 2))
                if cid.nil? || !present[cid]
                  ok = false
                  break
                end
                inputs << closure_retained_in_class(cd, glyphs, cid)
              end
              next unless ok

              rec_base = rule + 4 + ((glyph_count - 1) * 2)
              apply_records(reader, rec_base, subst_count, inputs, glyphs, depth)
            end
          end
          true
        end

        def close_context_format3(reader, abs, targets, glyphs, depth)
          data = reader[:data]
          glyph_count = opt16(data, abs + 2)
          return nil if glyph_count.nil?

          cov_offs = []
          glyph_count.times do |i|
            off = opt16(data, abs + 4 + (i * 2))
            return nil if off.nil?

            cov_offs << off
          end
          rec_pos = abs + 4 + (glyph_count * 2)
          subst_count = opt16(data, rec_pos)
          return nil if subst_count.nil?

          inputs = []
          cov_offs.each_with_index do |off, pos|
            cov = read_coverage(data, abs + off)
            return nil if cov.nil?

            retained = cov.select do |g|
              glyphs[g] && (pos.zero? || targets.nil? || targets[g])
            end
            return nil if retained.empty?

            inputs << retained
          end
          apply_records(reader, rec_pos + 2, subst_count, inputs, glyphs, depth)
          true
        end

        def close_chain_context(reader, abs, targets, glyphs, depth)
          data = reader[:data]
          case opt16(data, abs)
          when 1 then close_chain_format1(reader, abs, targets, glyphs, depth)
          when 2 then close_chain_format2(reader, abs, targets, glyphs, depth)
          when 3 then close_chain_format3(reader, abs, targets, glyphs, depth)
          end
        end

        def close_chain_format1(reader, abs, targets, glyphs, depth)
          data = reader[:data]
          cov_off = opt16(data, abs + 2)
          set_count = opt16(data, abs + 4)
          return if cov_off.nil? || set_count.nil?

          cov = read_coverage(data, abs + cov_off)
          return if cov.nil?

          cov.first(set_count).each_with_index do |g, i|
            next unless closure_accepted?(g, targets, glyphs)

            set_off = opt16(data, abs + 6 + (i * 2))
            return if set_off.nil?

            set_abs = abs + set_off
            rule_count = opt16(data, set_abs)
            return if rule_count.nil?

            rule_count.times do |r|
              rule_off = opt16(data, set_abs + 2 + (r * 2))
              return if rule_off.nil?

              rule = set_abs + rule_off
              res = close_chain_rule1(reader, rule, g, glyphs, depth)
              return if res.nil?
            end
          end
        end

        def close_chain_rule1(reader, rule, first, glyphs, depth)
          data = reader[:data]
          pos = rule
          bt = opt16(data, pos)
          return nil if bt.nil?

          pos += 2
          bt.times do
            g = opt16(data, pos)
            return nil if g.nil?

            pos += 2
            return true unless glyphs[g]
          end
          input_count = opt16(data, pos)
          return nil if input_count.nil?

          pos += 2
          return true if input_count.zero?

          inputs = [[first]]
          (1...input_count).each do
            g = opt16(data, pos)
            return nil if g.nil?

            pos += 2
            return true unless glyphs[g]

            inputs << [g]
          end
          lk = opt16(data, pos)
          return nil if lk.nil?

          pos += 2
          lk.times do
            g = opt16(data, pos)
            return nil if g.nil?

            pos += 2
            return true unless glyphs[g]
          end
          subst_count = opt16(data, pos)
          return nil if subst_count.nil?

          pos += 2
          apply_records(reader, pos, subst_count, inputs, glyphs, depth)
          true
        end

        def close_chain_format2(reader, abs, targets, glyphs, depth)
          data = reader[:data]
          cov_off = opt16(data, abs + 2)
          bt_cd_off = opt16(data, abs + 4)
          in_cd_off = opt16(data, abs + 6)
          lk_cd_off = opt16(data, abs + 8)
          set_count = opt16(data, abs + 10)
          return if [cov_off, bt_cd_off, in_cd_off, lk_cd_off, set_count].any?(&:nil?)

          cov = read_coverage(data, abs + cov_off)
          bt_cd = read_class_def(data, abs + bt_cd_off)
          in_cd = read_class_def(data, abs + in_cd_off)
          lk_cd = read_class_def(data, abs + lk_cd_off)
          return if [cov, bt_cd, in_cd, lk_cd].any?(&:nil?)

          bt_present = closure_retained_classes(bt_cd, glyphs)
          in_present = closure_retained_classes(in_cd, glyphs)
          lk_present = closure_retained_classes(lk_cd, glyphs)
          cov.each do |g|
            next unless closure_accepted?(g, targets, glyphs)

            cls = class_of(in_cd, g)
            next if cls >= set_count

            set_off = opt16(data, abs + 12 + (cls * 2))
            return if set_off.nil?
            next if set_off.zero?

            set_abs = abs + set_off
            rule_count = opt16(data, set_abs)
            return if rule_count.nil?

            rule_count.times do |r|
              rule_off = opt16(data, set_abs + 2 + (r * 2))
              return if rule_off.nil?

              rule = set_abs + rule_off
              close_chain_rule2(reader, rule, g, bt_cd, in_cd, lk_cd,
                                bt_present, in_present, lk_present, glyphs, depth)
            end
          end
        end

        def close_chain_rule2(reader, rule, first, _bt_cd, in_cd, _lk_cd,
                              bt_present, in_present, lk_present, glyphs, depth)
          data = reader[:data]
          pos = rule
          bt = opt16(data, pos)
          return nil if bt.nil?

          pos += 2
          bt.times do
            c = opt16(data, pos)
            return nil if c.nil?

            pos += 2
            return true unless bt_present[c]
          end
          input_count = opt16(data, pos)
          return nil if input_count.nil?

          pos += 2
          return true if input_count.zero?

          inputs = [[first]]
          (1...input_count).each do
            c = opt16(data, pos)
            return nil if c.nil?

            pos += 2
            return true unless in_present[c]

            inputs << closure_retained_in_class(in_cd, glyphs, c)
          end
          lk = opt16(data, pos)
          return nil if lk.nil?

          pos += 2
          lk.times do
            c = opt16(data, pos)
            return nil if c.nil?

            pos += 2
            return true unless lk_present[c]
          end
          subst_count = opt16(data, pos)
          return nil if subst_count.nil?

          pos += 2
          apply_records(reader, pos, subst_count, inputs, glyphs, depth)
          true
        end

        def close_chain_format3(reader, abs, targets, glyphs, depth)
          data = reader[:data]
          pos = abs + 2
          bt = opt16(data, pos)
          return nil if bt.nil?

          pos += 2
          bt.times do
            off = opt16(data, pos)
            return nil if off.nil?

            pos += 2
            cov = read_coverage(data, abs + off)
            return nil if cov.nil?
            return nil unless cov.any? { |g| glyphs[g] }
          end
          input_count = opt16(data, pos)
          return nil if input_count.nil?

          pos += 2
          inputs = []
          input_count.times do |i|
            off = opt16(data, pos)
            return nil if off.nil?

            pos += 2
            cov = read_coverage(data, abs + off)
            return nil if cov.nil?

            retained = cov.select do |g|
              glyphs[g] && (i != 0 || targets.nil? || targets[g])
            end
            return nil if retained.empty?

            inputs << retained
          end
          lk = opt16(data, pos)
          return nil if lk.nil?

          pos += 2
          lk.times do
            off = opt16(data, pos)
            return nil if off.nil?

            pos += 2
            cov = read_coverage(data, abs + off)
            return nil if cov.nil?
            return nil unless cov.any? { |g| glyphs[g] }
          end
          subst_count = opt16(data, pos)
          return nil if subst_count.nil?

          pos += 2
          apply_records(reader, pos, subst_count, inputs, glyphs, depth)
          true
        end

        def apply_records(reader, rec_base, subst_count, inputs, glyphs, depth)
          data = reader[:data]
          subst_count.times do |i|
            seq = opt16(data, rec_base + (i * 4))
            return if seq.nil?

            lookup_idx = opt16(data, rec_base + (i * 4) + 2)
            return if lookup_idx.nil?

            seq_glyphs = inputs[seq]
            next if seq_glyphs.nil?

            targets = {}
            seq_glyphs.each { |g| targets[g] = true if glyphs[g] }
            next if targets.empty?

            close_on(reader, lookup_idx, targets, glyphs, depth + 1)
          end
        end

        def close_reverse_chain(reader, abs, targets, glyphs)
          data = reader[:data]
          return if opt16(data, abs) != 1

          cov_off = opt16(data, abs + 2)
          return if cov_off.nil?

          cov = read_coverage(data, abs + cov_off)
          return if cov.nil?

          pos = abs + 4
          bt = opt16(data, pos)
          return if bt.nil?

          pos += 2
          bt.times do
            off = opt16(data, pos)
            return if off.nil?

            pos += 2
            c = read_coverage(data, abs + off)
            return if c.nil? || c.none? { |g| glyphs[g] }
          end
          lk = opt16(data, pos)
          return if lk.nil?

          pos += 2
          lk.times do
            off = opt16(data, pos)
            return if off.nil?

            pos += 2
            c = read_coverage(data, abs + off)
            return if c.nil? || c.none? { |g| glyphs[g] }
          end
          glyph_count = opt16(data, pos)
          return if glyph_count.nil?

          pos += 2
          additions = []
          cov.first(glyph_count).each_with_index do |g, i|
            next unless closure_accepted?(g, targets, glyphs)

            sub = opt16(data, pos + (i * 2))
            additions << sub if sub
          end
          additions.each { |g| glyphs[g] = true }
        end

        def default_feature_lookups(data)
          return nil if data.bytesize < 10

          feature_off = opt16(data, 6)
          return nil if feature_off.nil?

          count = opt16(data, feature_off)
          return nil if count.nil?

          lookups = []
          count.times do |i|
            rec = feature_off + 2 + (i * 6)
            tag = read_bytes(data, rec, 4)
            return nil if tag.nil?
            next unless DEFAULT_FEATURES.include?(tag)

            off = opt16(data, rec + 4)
            return nil if off.nil?

            feat = feature_off + off
            lcount = opt16(data, feat + 2)
            return nil if lcount.nil?

            lcount.times do |j|
              li = opt16(data, feat + 4 + (j * 2))
              lookups << li if li
            end
          end
          lookups.uniq.sort
        end

        # Expand a glyph set with every glyph reachable through GSUB
        # substitutions over the default shaping features.
        def gsub_closure(data, glyphs)
          reader = parse_gsub_reader(data)
          return unless reader

          allowed = default_feature_lookups(data)
          indices = if allowed.nil?
                      (0...reader[:lookups].length).to_a
                    else
                      allowed
                    end
          loop do
            before = glyphs.length
            indices.each { |idx| close_on(reader, idx, nil, glyphs, 0) }
            break if glyphs.length == before
          end
        end
      end
    end
  end
end
