# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Google Fonts CJK vertical metric schema.
      #
      # Port of Fontspector's `googlefonts/cjk_vertical_metrics` check. The
      # audit runs offline (as Fontspector with `skip_network`): the Google
      # Fonts onboarding lookup is skipped.
      #
      # Floating-point arithmetic is rounded to single precision at every step
      # (`f32`), mirroring the Fontspector implementation (and the native
      # tier's `f32`), so the reported numbers and the computed-BASE table are
      # identical in both tiers.
      class GooglefontsCjkVerticalMetricsCheck < Check
        F32_0_05 = [0.05].pack("g").unpack1("g")
        F32_0_075 = [0.075].pack("g").unpack1("g")
        F32_0_025 = [0.025].pack("g").unpack1("g")
        I32_MAX = 2_147_483_647
        I32_MIN = -2_147_483_648

        METRIC_KEYS = %i[
          h_icfb h_icft h_ideo h_idtp h_romn
          v_icfb v_icft v_ideo v_idtp v_romn
        ].freeze
        CJK_SCRIPTS = %w[hani jpan kore bopo hira hang jamo hant kana DFLT].freeze
        COMPARISON_LABELS = [
          "Baseline",
          "Horizontal icfb",
          "Horizontal icft",
          "Horizontal ideo",
          "Horizontal idtp",
          "Horizontal romn",
          "Vertical icfb",
          "Vertical icft",
          "Vertical ideo",
          "Vertical idtp",
          "Vertical romn",
        ].freeze

        # rubocop:disable-next Metrics/MethodLength
        def self.call(font)
          raise "Font lacks a family name" if FontFacts.best_familyname(font).nil?
          return [] unless FontFacts.cjk_font?(font)

          head = font.table("head")
          os2 = font.table("OS/2")
          hhea = font.table("hhea")
          upem = head.units_per_em.to_i
          os2_typo_ascender = os2.s_typo_ascender.to_i
          os2_typo_descender = os2.s_typo_descender.to_i
          os2_typo_linegap = os2.s_typo_line_gap.to_i
          hhea_ascent = hhea.ascent.to_i
          hhea_descent = hhea.descent.to_i
          hhea_linegap = hhea.line_gap.to_i
          os2_win_ascent = os2.us_win_ascent.to_i
          os2_win_descent = os2.us_win_descent.to_i

          mappings = cmap_mappings(font)
          glyphs = cjk_glyphs(mappings)
          return [] if glyphs.empty?

          actual_base = if font.has_table?("BASE")
                          data = font.table_data("BASE")
                          raise "BASE table must be readable" if data.nil?

                          BaseTable.from_base(data)
                        end
          actual_bounds = actual_base&.get_any_metrics

          maxp = font.table("maxp")
          num_glyphs = maxp.num_glyphs.to_i
          hmtx = font.table("hmtx")
          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          reader = BoundsReader.new(font)

          upem_f = f32(upem.to_f)
          advance_sum = glyphs.reduce(0.0) do |acc, gid|
            metric = hmtx.metric_for(gid)
            adv = metric ? metric[:advance_width].to_i : upem
            f32(acc + f32(adv.to_f))
          end
          average_width = f32(advance_sum / f32(glyphs.length.to_f))
          bounds = glyphs.filter_map { |gid| reader.bounds(gid) }
          computed = from_bounds(bounds, upem_f, average_width)

          issues = []
          issues << issue(
            severity: :info,
            message: "Computed BASE table entries: \n\n#{comparison_base_table(computed, actual_bounds)}",
            location: "BASE",
          )

          if (os2.fs_selection.to_i & 0x0080).zero?
            issues << issue(severity: :error,
                            message: "OS/2 fsSelection bit 7 must be enabled",
                            location: "OS/2.fsSelection")
          end

          expected_os2_ascender = f32(
            (actual_bounds && !actual_bounds[:h_idtp].nil? ? actual_bounds[:h_idtp] : computed[:h_idtp]) +
            f32(F32_0_075 * upem_f),
          )
          unless close_enough?(
            f32(os2_typo_ascender.to_f),
            f32(F32_0_025 * upem_f), expected_os2_ascender
          )
            issues << issue(
              severity: :error,
              message: format(
                "OS/2.sTypoAscender is %<value>d; it should be between %<low>.0f and %<high>.0f",
                value: os2_typo_ascender,
                low: f32(expected_os2_ascender - f32(F32_0_025 * upem_f)),
                high: f32(expected_os2_ascender + f32(F32_0_025 * upem_f)),
              ),
              location: "OS/2.sTypoAscender",
            )
          end

          expected_os2_descender = f32(
            (actual_bounds && !actual_bounds[:h_ideo].nil? ? actual_bounds[:h_ideo] : computed[:h_ideo]) -
            f32(F32_0_075 * upem_f),
          )
          unless close_enough?(
            f32(os2_typo_descender.to_f),
            f32(F32_0_025 * upem_f), expected_os2_descender
          )
            issues << issue(
              severity: :error,
              message: format(
                "OS/2.sTypoDescender is %<value>d; it should be between %<low>.0f and %<high>.0f",
                value: os2_typo_descender,
                low: f32(expected_os2_descender - f32(F32_0_025 * upem_f)),
                high: f32(expected_os2_descender + f32(F32_0_025 * upem_f)),
              ),
              location: "OS/2.sTypoDescender",
            )
          end

          unless os2_typo_linegap.zero?
            issues << issue(
              severity: :error,
              message: "OS/2.sTypoLineGap is #{os2_typo_linegap}; it should be 0",
              location: "OS/2.sTypoLineGap",
            )
          end

          unless hhea_linegap.zero?
            issues << issue(
              severity: :error,
              message: "hhea.lineGap is #{hhea_linegap}; it should be 0",
              location: "hhea.lineGap",
            )
          end

          verts = GsubShaper.vertical_glyphs(font).to_h { |gid| [gid, true] }
          all_bboxes = []
          num_glyphs.times do |gid|
            next if verts[gid]

            b = reader.bounds(gid)
            all_bboxes << [b[3], b[1]] if b
          end
          ymaxes = all_bboxes.map(&:first)
          ymins = all_bboxes.map(&:last)
          if (bbox_ymax = ymaxes.max) && (os2_win_ascent != bbox_ymax)
            issues << issue(
              severity: :error,
              message: "OS/2.usWinAscent is #{os2_win_ascent}; it should be " \
                       "#{rust_f32_display(bbox_ymax)}",
              location: "OS/2.usWinAscent",
            )
          end
          if (bbox_ymin = ymins.min) && (os2_win_descent != f32(bbox_ymin.abs))
            issues << issue(
              severity: :error,
              message: "OS/2.usWinDescent is #{os2_win_descent}; it should be " \
                       "#{rust_f32_display(f32(bbox_ymin.abs))}",
              location: "OS/2.usWinDescent",
            )
          end

          if hhea_ascent != os2_typo_ascender
            issues << issue(
              severity: :error,
              message: "hhea.ascent must match OS/2.sTypoAscender",
              location: "hhea.ascent",
            )
          end
          if hhea_descent.abs != os2_typo_descender.abs
            issues << issue(
              severity: :error,
              message: "hhea.descent must match absolute value of OS/2.sTypoDescender",
              location: "hhea.descent",
            )
          end

          font_is_square = f32(f32(average_width - upem_f).abs / upem_f) < 0.01
          if actual_base
            actual_base.validate(issues, computed, average_width, upem_f)
          else
            suffix = font_is_square ? "" : " and idtp"
            issues << issue(
              severity: :error,
              message: "A BASE table with correct icfb/icft/ideo/romn#{suffix} " \
                       "baselines should be present",
              location: "BASE",
            )
          end

          unless font.has_table?("vmtx")
            issues << issue(severity: :error,
                            message: "A vmtx table should be present",
                            location: "vmtx")
          end
          unless font.has_table?("vhea")
            issues << issue(severity: :error,
                            message: "A vhea table should be present",
                            location: "vhea")
          end

          issues
        end

        # ── f32 / formatting helpers ───────────────────────────────────────

        def self.f32(value)
          [value.to_f].pack("g").unpack1("g")
        end

        def self.close_enough?(value, tolerance, expected)
          f32(value.to_f - expected.to_f).abs <= tolerance
        end

        def self.f32_as_i32(value)
          return 0 if value.nan?
          return I32_MAX if value >= I32_MAX.to_f
          return I32_MIN if value <= I32_MIN.to_f

          value.to_i
        end

        # Rust f32 `Display`: the shortest decimal that round-trips to the same
        # single-precision value, without exponent notation.
        def self.rust_f32_display(value)
          v = f32(value)
          return v.to_i.to_s if v == v.to_i

          (1..9).each do |precision|
            text = format("%.#{precision}f", v)
            return text if f32(text.to_f) == v
          end
          v.to_s
        end

        def self.from_bounds(bounds, upem, average_width)
          n = f32(bounds.length.to_f)
          y_sum = bounds.reduce(0.0) do |acc, b|
            f32(acc + f32(f32(b[3] + b[1]) / 2.0))
          end
          bbox_y_average = f32(y_sum / n)
          h_idtp = f32(bbox_y_average + f32(upem / 2.0))
          h_ideo = f32(bbox_y_average - f32(upem / 2.0))
          sum_component = lambda do |index|
            bounds.reduce(0.0) { |acc, b| f32(acc + b[index]) }
          end
          average_top = f32(sum_component.call(3) / n)
          average_bottom = f32(sum_component.call(1) / n)
          average_left = f32(sum_component.call(0) / n)
          average_right = f32(sum_component.call(2) / n)
          {
            h_icfb: average_bottom,
            h_icft: average_top,
            h_ideo: h_ideo,
            h_idtp: h_idtp,
            h_romn: 0.0,
            v_icfb: average_left,
            v_icft: average_right,
            v_ideo: 0.0,
            v_idtp: average_width,
            v_romn: f32(-h_ideo),
          }
        end

        def self.comparison_base_table(computed, actual)
          computed_col = METRIC_KEYS.map do |key|
            value = computed[key]
            value.nil? ? "N/A" : f32_as_i32(value).to_s
          end
          columns = [
            COMPARISON_LABELS.dup,
            ["Computed"] + computed_col,
          ]
          if actual
            actual_col = METRIC_KEYS.map do |key|
              value = actual[key]
              value.nil? ? "N/A" : rust_f32_display(value)
            end
            columns << (["BASE table"] + actual_col)
          end
          render_markdown_table(columns)
        end

        def self.render_markdown_table(columns)
          columns.length
          nrows = columns.empty? ? 0 : columns.first.length
          widths = columns.map { |col| col.map(&:length).max || 0 }
          lines = []
          nrows.times do |row|
            cells = columns.each_with_index.map do |col, c|
              cell = col[row] || ""
              cell + (" " * [widths[c] - cell.length, 0].max)
            end
            lines << "| #{cells.join(' | ')} |"
            next unless row.zero?

            sep = widths.map { |w| "-" * (w + 2) }
            lines << "|#{sep.join('|')}|"
          end
          lines.join("\n")
        end

        # ── CJK glyph selection ────────────────────────────────────────────

        def self.cmap_mappings(font)
          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          cmap ? cmap.unicode_mappings : {}
        end

        def self.cjk_glyphs(mappings)
          cps = mappings.keys.select { |cp| FontFacts.cjk_codepoint?(cp) }.sort
          glyphs = cps.filter_map do |cp|
            next unless (0x4E00...0x9FFF).cover?(cp) ||
              (0x3400...0x4DBF).cover?(cp) ||
              (0x20000...0x2A6DF).cover?(cp)

            mappings[cp]
          end
          if glyphs.empty?
            glyphs = cps.filter_map do |cp|
              next unless (0xAC00..0xD7AF).cover?(cp) ||
                (0x3040..0x30FF).cover?(cp) ||
                (0xFF00..0xFFEF).cover?(cp)

              mappings[cp]
            end
          end
          glyphs
        end

        # skrifa's unscaled `glyph_metrics.bounds`: the glyf header bbox for
        # static glyf fonts (empty glyph: all zeros), and the outline control
        # bounds for CFF/CFF2 or variable (`gvar`) fonts.
        class BoundsReader
          def initialize(font)
            @font = font
            @outline_mode = font.has_table?("gvar") ||
              font.has_table?("CFF ") ||
              font.has_table?("CFF2")
            @cache = {}
            if @outline_mode
              @cff = font.has_table?("CFF ") ? font.table("CFF ") : nil
            else
              @glyf = font.has_table?("glyf") ? font.table("glyf") : nil
              if @glyf
                @loca = font.table("loca")
                @head = font.table("head")
                @maxp = font.table("maxp")
                begin
                  unless @loca.parsed?
                    ctx = @loca.parse_with_context(@head.index_to_loc_format,
                                                   @maxp.num_glyphs)
                  end
                  @glyf_context = !ctx.nil? || @loca.parsed?
                rescue StandardError
                  @glyf_context = false
                end
              end
            end
          end

          def bounds(gid)
            return @cache[gid] if @cache.key?(gid)

            @cache[gid] = compute_bounds(gid)
          end

          private

          def compute_bounds(gid)
            if @outline_mode
              return cff_bounds(gid) if @cff

              extractor_bounds(gid)
            else
              return nil unless @glyf && @glyf_context

              empty = false
              glyph = begin
                g = @glyf.glyph_for(gid, @loca, @head)
                empty = true if g.nil?
                g
              rescue StandardError
                nil
              end
              return nil unless glyph || empty
              return [0.0, 0.0, 0.0, 0.0] if empty

              [
                f32(glyph.x_min.to_f),
                f32(glyph.y_min.to_f),
                f32(glyph.x_max.to_f),
                f32(glyph.y_max.to_f),
              ]
            end
          end

          def cff_bounds(gid)
            charstring = begin
              @cff.charstring_for_glyph(gid)
            rescue StandardError
              nil
            end
            return nil unless charstring

            bbox = begin
              charstring.bounding_box
            rescue StandardError
              nil
            end
            return nil unless bbox

            bbox.map { |v| f32(v.to_f) }
          end

          def extractor_bounds(gid)
            outline = begin
              OutlineExtractor.new(@font).extract(gid)
            rescue StandardError
              nil
            end
            return nil unless outline

            points = outline.points
            return nil if points.empty?

            xs = points.map { |p| p[:x].to_f }
            ys = points.map { |p| p[:y].to_f }
            [f32(xs.min), f32(ys.min), f32(xs.max), f32(ys.max)]
          end

          def f32(value)
            GooglefontsCjkVerticalMetricsCheck.f32(value)
          end
        end

        # `SimpleCjkBaseTable`: the BASE table's horizontal axis scripts with
        # their default baselines and icfb/icft/ideo/romn[/idtp] coordinates.
        # Scripts are kept sorted by tag (Fontspector iterates a HashMap).
        class BaseTable
          def self.from_base(data)
            if data.bytesize < 8
              raise "BASE table must have a horizontal axis"
            end

            horiz_off = u16(data, 4).to_i
            raise "BASE table must have a horizontal axis" if horiz_off.zero?

            horiz = data.byteslice(horiz_off, data.bytesize - horiz_off)
            raise "BASE table must have a horizontal axis" unless horiz

            horizontal = read_axis(
              horiz, "BASE table must have a horizontal tag list",
              "BASE table must have a horizontal script list"
            )
            vert_off = u16(data, 6).to_i
            raise "BASE table must have a vertical axis" if vert_off.zero?

            vert = data.byteslice(vert_off, data.bytesize - vert_off)
            raise "BASE table must have a vertical axis" unless vert

            vertical = read_axis(
              vert, "BASE table must have a vertical tag list",
              "BASE table must have a vertical script list"
            )
            new(horizontal, vertical)
          end

          def self.read_axis(axis, missing_tags, missing_axis)
            tag_list_off = u16(axis, 0).to_i
            raise missing_tags if tag_list_off.zero?

            tag_list = axis.byteslice(tag_list_off, axis.bytesize - tag_list_off)
            raise missing_tags unless tag_list

            tag_count = u16(tag_list, 0).to_i
            tags = []
            tag_count.times do |i|
              raw = tag_list.byteslice(2 + (i * 4), 4)
              break unless raw && raw.bytesize == 4

              tags << raw
            end
            script_list_off = u16(axis, 2).to_i
            raise missing_axis if script_list_off.zero?

            script_list = axis.byteslice(script_list_off, axis.bytesize - script_list_off)
            raise missing_axis unless script_list

            record_count = u16(script_list, 0).to_i
            out = {}
            record_count.times do |i|
              raw = script_list.byteslice(2 + (i * 6), 6)
              break unless raw && raw.bytesize == 6

              script_tag = raw.byteslice(0, 4)
              offset = raw.byteslice(4, 2).unpack1("n")
              out[script_tag] = parse_script(script_list, offset, tags)
            end
            out.sort.to_h
          end

          def self.parse_script(script_list, offset, tags)
            script = script_list.byteslice(offset, script_list.bytesize - offset)
            raise "BASE table must have base values" unless script

            values_off = u16(script, 0).to_i
            raise "BASE table must have base values" if values_off.zero?

            values = script.byteslice(values_off, script.bytesize - values_off)
            raise "BASE table must have base values" unless values

            default_index = u16(values, 0).to_i
            default_baseline = tags[default_index]
            raise "BASE table must have a default baseline" unless default_baseline

            coord_count = u16(values, 2).to_i
            collection = {}
            tags.each_with_index do |tag, i|
              break if i >= coord_count

              off = u16(values, 4 + (i * 2))
              break if off.nil?

              coord = values.byteslice(off, values.bytesize - off)
              next unless coord && coord.bytesize >= 4

              collection[tag] = coord.byteslice(2, 2).unpack1("s>")
            end
            [default_baseline, collection]
          end

          def self.u16(data, offset)
            return nil if data.nil? || offset.nil? || offset.negative?

            b = data.byteslice(offset, 2)
            b && b.bytesize == 2 ? b.unpack1("n") : nil
          end

          def initialize(horizontal, vertical)
            @axes = {}
            horizontal.each do |script_tag, (default_baseline, collection)|
              vertical_collection = vertical[script_tag]&.last
              @axes[script_tag] = [default_baseline, build_metrics(collection, vertical_collection)]
            end
          end

          def get_any_metrics
            @axes.empty? ? nil : @axes.values.first[1]
          end

          def validate(issues, computed_bounds, average_width, upem)
            font_is_square = GooglefontsCjkVerticalMetricsCheck.f32(
              GooglefontsCjkVerticalMetricsCheck.f32(average_width - upem).abs / upem,
            ) < 0.01
            @axes.each do |script_tag, (default_baseline, metrics)|
              expected_default = cjk_script?(script_tag) ? "ideo" : "romn"
              if default_baseline != expected_default
                issues << GooglefontsCjkVerticalMetricsCheck.issue(
                  severity: :error,
                  message: "Default baseline for script #{display(script_tag)} " \
                           "should be #{expected_default}, but is " \
                           "#{display(default_baseline)}",
                  location: "BASE",
                )
              end
              [
                [:h_icfb, "horizontal-icfb"],
                [:h_icft, "horizontal-icft"],
                [:h_ideo, "horizontal-ideo"],
                [:h_romn, "horizontal-romn"],
                [:v_icfb, "vertical-icfb"],
                [:v_icft, "vertical-icft"],
                [:v_ideo, "vertical-ideo"],
                [:v_romn, "vertical-romn"],
              ].each do |key, tag_name|
                validate_metric(issues, script_tag, computed_bounds[key],
                                metrics[key], upem, tag_name)
              end
              next if font_is_square

              validate_metric(issues, script_tag, computed_bounds[:h_idtp],
                              metrics[:h_idtp], upem, "horizontal-idtp")
              validate_metric(issues, script_tag, computed_bounds[:v_idtp],
                              metrics[:v_idtp], upem, "vertical-idtp")
            end
          end

          private

          def display(tag)
            tag.dup.force_encoding(Encoding::UTF_8)
          end

          def cjk_script?(tag)
            GooglefontsCjkVerticalMetricsCheck::CJK_SCRIPTS.include?(tag)
          end

          def build_metrics(collection, vertical_collection)
            get = lambda do |coll, tag|
              return nil unless coll

              v = coll[tag]
              v.nil? ? nil : GooglefontsCjkVerticalMetricsCheck.f32(v.to_f)
            end
            {
              h_icfb: get.call(collection, "icfb"),
              h_icft: get.call(collection, "icft"),
              h_ideo: get.call(collection, "ideo"),
              h_idtp: get.call(collection, "idtp"),
              h_romn: get.call(collection, "romn"),
              v_icfb: get.call(vertical_collection, "icfb"),
              v_icft: get.call(vertical_collection, "icft"),
              v_ideo: get.call(vertical_collection, "ideo"),
              v_idtp: get.call(vertical_collection, "idtp"),
              v_romn: get.call(vertical_collection, "romn"),
            }
          end

          def validate_metric(issues, script_tag, expected_value, actual_value,
                              upem, tag_name)
            label = tag_name.tr("-", " ")
            script = display(script_tag)
            if actual_value
              tolerance = GooglefontsCjkVerticalMetricsCheck.f32(
                GooglefontsCjkVerticalMetricsCheck::F32_0_05 * upem,
              )
              unless GooglefontsCjkVerticalMetricsCheck.close_enough?(
                actual_value, tolerance, expected_value
              )
                issues << GooglefontsCjkVerticalMetricsCheck.issue(
                  severity: :error,
                  message: format(
                    "%<label>s for script %<script>s is %<actual>.0f; " \
                    "it should be %<expected>.0f within 5%% of upem",
                    label: label, script: script, actual: actual_value,
                    expected: expected_value
                  ),
                  location: "BASE",
                )
              end
            else
              issues << GooglefontsCjkVerticalMetricsCheck.issue(
                severity: :error,
                message: "#{label} for script #{script} should be present",
                location: "BASE",
              )
            end
          end
        end

        def self.code
          :"googlefonts/cjk_vertical_metrics"
        end
      end
    end
  end
end
