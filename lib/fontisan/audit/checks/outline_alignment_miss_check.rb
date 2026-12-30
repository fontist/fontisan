# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # On-curve points close to (but not on) the baseline, ascender,
      # descender, x-height and cap-height lines.
      #
      # Port of Fontspector's `outline_alignment_miss` check.
      class OutlineAlignmentMissCheck < Check
        EPSILON = 2

        def self.call(font)
          return [] unless font.has_table?("OS/2")

          os2 = font.table("OS/2")
          problems = []
          alignments = [["baseline", 0],
                        ["ascender", os2.s_typo_ascender],
                        ["descender", os2.s_typo_descender]]
          x_height = os2.sx_height
          alignments << ["x-height", x_height] if x_height
          cap_height = os2.s_cap_height
          if cap_height
            alignments << ["cap-height", cap_height]
          else
            problems << issue(
              severity: :warning,
              message: "x-height and cap-height checks are skipped because " \
                       "OS/2 table version is only #{os2.version} and " \
                       "version >= 2 is required for those checks.",
              location: "OS/2",
            )
          end

          extractor = font.has_table?("glyf") ? OutlineExtractor.new(font) : nil
          names = GlyphNames.table(font)
          reverse = OutlineGeometry.reverse_codepoints(
            OutlineGeometry.unicode_mappings(font),
          )
          warnings = []
          OutlineGeometry.glyph_count(font).times do |gid|
            name = OutlineGeometry.name_with_codepoint(
              names.name(gid), reverse, gid
            )
            uppercase = name.bytesize > 1 || name.upcase == name
            OutlineGeometry.contours(font, gid, extractor: extractor).each do |contour|
              OutlineGeometry.contour_points(contour).each do |x, y|
                actual = saturate_i16(y)
                alignments.each do |line, expected|
                  next if line == "x-height" && uppercase
                  next unless close_but_not_on?(expected, actual, EPSILON)

                  warnings << [name, x, y, line, expected]
                end
              end
            end
            return problems if warnings.length > 100
          end

          unless warnings.empty?
            bullets = warnings.map do |name, x, y, line, expected|
              "* - #{name}: X=#{OutlineGeometry.f64_display(x)}," \
                "Y=#{OutlineGeometry.f64_display(y)} (should be at " \
                "#{line} #{expected}?)"
            end.join("\n")
            problems << issue(
              severity: :warning,
              message: "The following glyphs have on-curve points which have " \
                       "potentially incorrect y coordinates:\n\n#{bullets}",
              location: "outlines",
            )
          end
          problems
        end

        def self.saturate_i16(value)
          v = value.to_i
          return -32_768 if v < -32_768
          return 32_767 if v > 32_767

          v
        end
        private_class_method :saturate_i16

        def self.close_but_not_on?(expected, actual, epsilon)
          diff = actual.to_i - expected.to_i
          diff.abs <= epsilon && actual.to_i != expected.to_i
        end
        private_class_method :close_but_not_on?

        def self.code
          :outline_alignment_miss
        end
      end
    end
  end
end
