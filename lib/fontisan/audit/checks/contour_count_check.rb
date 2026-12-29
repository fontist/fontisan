# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Glyphs should have the recommended number of contours.
      #
      # Port of Fontspector's `contour_count` check.
      class ContourCountCheck < Check
        MESSAGE = "This check inspects the glyph outlines and detects the total number of contours in each of them. The expected values are\n     inferred from the typical amounts of contours observed in a\n     large collection of reference font families. The divergences\n     listed below may simply indicate a significantly different\n     design on some of your glyphs. On the other hand, some of these\n     may flag actual bugs in the font such as glyphs mapped to an\n     incorrect codepoint. Please consider reviewing the design and\n     codepoint assignment of these to make sure they are correct.\n\n\n    The following glyphs do not have the recommended number of contours:\n"

        def self.call(font)
          return [] if FontFacts.unsupported_outlines?(font)

          maxp = font.table("maxp")
          glyph_count = maxp.num_glyphs.to_i
          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          mappings = cmap ? cmap.unicode_mappings.sort_by { |cp, _| cp } : []
          reverse = {}
          mappings.each { |cp, gid| reverse[gid] = cp }
          names = GlyphNames.table(font)
          accessor = GlyphAccessor.new(font)
          bad = []
          zero = []
          glyph_count.times do |gid|
            cp = reverse[gid]
            glyph_name = names.name(gid)
            expected = if cp
                         DesiredGlyphData::BY_UNICODE[cp]
                       else
                         DesiredGlyphData::BY_NAME[glyph_name]
                       end
            next unless expected

            outline = begin
              accessor.outline_for_id(gid)
            rescue StandardError
              nil
            end
            count = outline ? outline.contours.length : 0
            next if expected.include?(count)

            item = [glyph_name, cp, count, expected]
            if count.zero?
              zero << item
            else
              bad << item
            end
          end

          issues = []
          unless bad.empty?
            messages = bad.map { |item| format_issue(*item) }
            bullets = messages.map { |m| "* #{m}" }.join("\n")
            issues << issue(severity: :warning,
                            message: MESSAGE + bullets,
                            location: "outlines")
          end
          unless zero.empty?
            messages = zero.map { |item| format_issue(*item) }
            bullets = messages.map { |m| "* #{m}" }.join("\n")
            issues << issue(
              severity: :error,
              message: "The following glyphs have no contours even though they " \
                       "were expected to have some:\n#{bullets}",
              location: "outlines",
            )
          end
          issues
        end

        def self.format_issue(name, cp, count, expected)
          where = cp ? format("U+%04X", cp) : "unencoded"
          "#{name} (#{where}): found #{count}, expected one of: #{expected.inspect}"
        end
        private_class_method :format_issue

        def self.code
          :contour_count
        end
      end
    end
  end
end
