# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Tabular glyphs should not be kerned with tabular numerals.
      #
      # Port of Fontspector's `tabular_kerning` check. When the font has a
      # `tnum` GSUB feature, tabular numerals are the substitution targets for
      # numeral inputs and tabular glyphs are the other substitution targets;
      # otherwise the glyphs whose advance equals the shared numeral width and
      # whose Unicode category is a number, math or currency symbol are the
      # tabular symbols. Any GPOS PairPos rule with a non-zero xAdvance between
      # those glyphs and the tabular numerals is reported.
      class TabularKerningCheck < Check
        NUMERALS = (0x30..0x39)

        def self.call(font)
          gsub = Wave21Support.table_data(font, "GSUB")
          gpos = Wave21Support.table_data(font, "GPOS")
          tnum = Wave21Support.gsub_tnum(gsub)
          return [] unless Wave21Support.has_feature?(gpos, "kern")

          mappings = unicode_mappings(font)
          return [] unless mappings

          numeral_glyphs = NUMERALS.filter_map { |cp| mappings[cp] }.uniq
          return [] if numeral_glyphs.length < 10

          unicode_per_glyph = {}
          mappings.sort_by { |cp, _gid| cp }.each do |cp, gid|
            unicode_per_glyph[gid] = cp
          end

          tabular_numerals, tabular_glyphs =
            if tnum[:present]
              tnum_tables(gsub, tnum[:lookups], numeral_glyphs)
            else
              width_tables(font, numeral_glyphs, unicode_per_glyph)
            end
          return [] if tabular_numerals.empty?

          kernels = Wave21Support.gpos_kernels(gpos)
          return [] if kernels.empty?

          left_glyphs = (tabular_glyphs.keys + tabular_numerals.keys).uniq.sort
          right_glyphs = tabular_numerals.keys.sort
          names = {}
          [left_glyphs + right_glyphs].flatten.each do |gid|
            names[gid] ||= Wave21Support.glyph_name(font, gid)
          end

          issues = []
          left_glyphs.each do |left|
            right_glyphs.each do |right|
              next unless kernels.any? do |kernel|
                Wave21Support.kernel_has_kerning?(kernel, left, right)
              end

              issues << issue(
                severity: :error,
                message: "Kerning between #{names[left]} and #{names[right]}",
                location: "GPOS.lookups",
              )
            end
          end
          issues
        end

        def self.unicode_mappings(font)
          return nil unless font.has_table?("cmap")

          cmap = font.table("cmap")
          cmap&.unicode_mappings
        rescue StandardError
          nil
        end

        def self.tnum_tables(gsub, tnum_lookups, numeral_glyphs)
          tabular_numerals = {}
          numeral_glyphs.each { |gid| tabular_numerals[gid] = true }
          tabular_glyphs = {}
          Wave21Support.gsub_substitutions(gsub, tnum_lookups).each do |lhs, rhs|
            rhs.each do |gid|
              if lhs.length == 1 && numeral_glyphs.include?(lhs[0])
                tabular_numerals.delete(lhs[0])
                tabular_numerals[gid] = true
              else
                tabular_glyphs[gid] = true
              end
            end
          end
          [tabular_numerals, tabular_glyphs]
        end

        def self.width_tables(font, numeral_glyphs, unicode_per_glyph)
          hmtx = Wave21Support.hmtx_metrics(font)
          hhea = Wave21Support.table_data(font, "hhea")
          number_of_h_metrics = Wave21Support.u16(hhea, 34)
          return [{}, {}] unless hmtx && number_of_h_metrics

          widths = numeral_glyphs.filter_map do |gid|
            hmtx[gid] && hmtx[gid][0]
          end.uniq
          return [{}, {}] unless widths.length == 1

          tabular_width = widths[0]
          tabular_numerals = {}
          numeral_glyphs.each { |gid| tabular_numerals[gid] = true }
          tabular_glyphs = {}
          number_of_h_metrics.times do |gid|
            next if tabular_numerals.key?(gid)

            metric = hmtx[gid]
            next unless metric && metric[0] == tabular_width

            codepoint = unicode_per_glyph[gid]
            next unless codepoint && Wave21Support.symbol_codepoint?(codepoint)

            tabular_glyphs[gid] = true
          end
          [tabular_numerals, tabular_glyphs]
        end

        def self.code
          :tabular_kerning
        end
      end
    end
  end
end
