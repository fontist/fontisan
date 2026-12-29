# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Monospaced metadata (post.isFixedPitch, PANOSE, hhea and hmtx) must
      # agree with the font's actual widths.
      #
      # Port of Fontspector's `opentype/monospace` check.
      class OpentypeMonospaceCheck < Check
        REQUIRED_TABLES = %w[hhea hmtx OS/2 post].freeze
        SKIP_CATEGORIES = %w[Zl Zp Cc].freeze

        def self.call(font)
          REQUIRED_TABLES.each do |tag|
            next if font.has_table?(tag)

            return [issue(severity: :error,
                          message: "Font is missing a required table: #{tag}",
                          location: "tables")]
          end

          hhea = font.table("hhea")
          hmtx = font.table("hmtx")
          os2 = font.table("OS/2")
          post = font.table("post")
          maxp = font.table("maxp")
          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          glyph_count = maxp.num_glyphs.to_i
          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          mappings = cmap ? cmap.unicode_mappings.sort_by { |cp, _| cp } : []
          names = GlyphNames.table(font)

          stats = glyph_metrics_stats(hmtx, mappings, glyph_count, font)
          issues = []
          advance_width_max = hhea.advance_width_max.to_i
          if advance_width_max != stats[:width_max]
            issues << issue(
              severity: :error,
              message: "Value of hhea.advanceWidthMax should be set to " \
                       "#{stats[:width_max]} but got #{advance_width_max} instead.",
              location: "hhea.advanceWidthMax",
            )
          end

          post_isfixedpitch = post.is_fixed_pitch.to_i
          panose = Array(os2.panose)
          if stats[:seems_monospaced]
            check_monospaced(font, hhea, hmtx, panose, post_isfixedpitch,
                             stats, glyph_count, names, issues)
          else
            check_proportional(panose, post_isfixedpitch, issues)
          end
          issues
        end

        def self.check_monospaced(font, hhea, hmtx, panose, post_isfixedpitch,
                                  stats, glyph_count, names, issues)
          number_of_h_metrics = hhea.number_of_h_metrics.to_i
          if number_of_h_metrics != 3
            issues << issue(
              severity: :warning,
              message: "The OpenType spec recommends at https://learn.microsoft.com/en-us/typography/opentype/spec/recom#hhea-table that hhea.numberOfHMetrics be set to 3 but this font has #{number_of_h_metrics} instead.\nPlease read https://github.com/fonttools/fonttools/issues/3014 to decide whether this makes sense for your font.",
              location: "hhea.numberOfHMetrics",
            )
          end
          unless panose_is_monospaced?(panose)
            advise = panose_expected(panose[0].to_i)
            issues << issue(
              severity: :error,
              message: "The PANOSE numbers are incorrect for a monospaced font. #{advise}",
              location: "OS/2.panose",
            )
          end
          outliers = []
          hmtx.h_metrics.each_with_index do |metric, gid|
            next unless gid.positive?

            glyph_name = names.name(gid)
            next if [".null", "NULL"].include?(glyph_name)

            advance = metric[:advance_width].to_i
            next if advance.zero? || advance == stats[:most_common_width]

            outliers << [gid, glyph_name, advance]
          end
          outliers_ratio = outliers.length.to_f / glyph_count * 100.0
          if outliers_ratio.positive?
            bullets = outliers.map do |gid, glyph_name, advance|
              "* #{glyph_name} (#{gid}), width: #{advance}"
            end.join("\n")
            issues << issue(
              severity: :warning,
              message: "Font is monospaced (common width = #{stats[:most_common_width]}) " \
                       "but #{outliers.length} glyphs (#{format('%.2f', outliers_ratio)}%) " \
                       "have a different width. You should check the widths of:\n\n#{bullets}",
              location: "hmtx.advanceWidth",
            )
          elsif post_isfixedpitch.zero?
            issues << issue(
              severity: :error,
              message: "On monospaced fonts, the value of post.isFixedPitch must be set " \
                       "to a non-zero value (meaning 'fixed width monospaced'), but got " \
                       "#{post_isfixedpitch} instead.",
              location: "post.isFixedPitch",
            )
          end
        end
        private_class_method :check_monospaced

        def self.check_proportional(panose, post_isfixedpitch, issues)
          unless post_isfixedpitch.zero?
            issues << issue(
              severity: :error,
              message: "On non-monospaced fonts, the value of post.isFixedPitch must be " \
                       "set to a zero value (meaning 'not monospaced'), but got " \
                       "#{post_isfixedpitch} instead.",
              location: "post.isFixedPitch",
            )
          end
          return unless panose[3].to_i == 9

          issues << issue(
            severity: :error,
            message: "On non-monospaced fonts, the OS/2.panose.bProportion value can be " \
                     "set to any value except 9 (proportion: monospaced) which is the bad " \
                     "value we got in this font.",
            location: "OS/2.panose",
          )
        end
        private_class_method :check_proportional

        def self.glyph_metrics_stats(hmtx, mappings, glyph_count, font)
          all_widths = []
          glyph_count.times do |gid|
            metric = hmtx.metric_for(gid)
            width = metric ? metric[:advance_width].to_i : nil
            all_widths << width if width && !width.zero?
          end
          width_max = all_widths.max || 0
          most_common_width = most_common(all_widths).first
          ascii_ids = (32..127).filter_map { |ch| mappings.assoc(ch)&.last }
          seems_monospaced = if ascii_ids.length > 76
                               ascii_widths = ascii_ids.filter_map do |gid|
                                 metric = hmtx.metric_for(gid)
                                 width = metric ? metric[:advance_width].to_i : nil
                                 width unless width.nil? || width.zero?
                               end
                               most_common(ascii_widths).last > ascii_widths.length * 0.8
                             else
                               widths = {}
                               mappings.each do |cp, gid|
                                 next if skip_codepoint?(cp)
                                 next if GdefClasses.glyph_class(font, gid) == 3

                                 metric = hmtx.metric_for(gid)
                                 width = metric ? metric[:advance_width].to_i : nil
                                 widths[width] = true if width && !width.zero?
                               end
                               widths.length <= 2
                             end
          { seems_monospaced: seems_monospaced,
            width_max: width_max,
            most_common_width: most_common_width }
        end
        private_class_method :glyph_metrics_stats

        def self.skip_codepoint?(cp)
          SKIP_CATEGORIES.any? { |cat| UnicodeCategories.in_category?(cat, cp) }
        end
        private_class_method :skip_codepoint?

        # [most common width (smallest width on a tie), count]; [0, 0] when
        # there are no widths.
        def self.most_common(widths)
          counts = Hash.new(0)
          widths.each { |width| counts[width] += 1 }
          best_width = 0
          best_count = 0
          counts.keys.sort.each do |width|
            count = counts[width]
            next unless count > best_count

            best_width = width
            best_count = count
          end
          [best_width, best_count]
        end
        private_class_method :most_common

        def self.panose_is_monospaced?(panose)
          family = panose[0].to_i
          proportion = panose[3].to_i
          (family == 2 && proportion == 9) ||
            (family == 3 && proportion == 3) ||
            (family == 5 && proportion == 3)
        end
        private_class_method :panose_is_monospaced?

        def self.panose_expected(family_type)
          if family_type == 2
            return "Please set PANOSE Proportion to 9 (monospaced)"
          end
          if [3, 5].include?(family_type)
            return "Please set PANOSE Spacing to 3 (monospaced)"
          end

          ""
        end
        private_class_method :panose_expected

        def self.code
          :"opentype/monospace"
        end
      end
    end
  end
end
