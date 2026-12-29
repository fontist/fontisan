# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Base glyphs must have a non-zero advance width, and characters expected
      # to be zero-width must not have a width.
      #
      # Port of Fontspector's `base_has_width` check.
      class BaseHasWidthCheck < Check
        ZERO_WIDTH_CHARS = [
          [0xFEFF, "ZERO WIDTH NO-BREAK SPACE"],
          [0x200B, "ZERO WIDTH SPACE"],
          [0x200C, "ZERO WIDTH NON-JOINER"],
          [0x200D, "ZERO WIDTH JOINER"],
          [0x2060, "WORD JOINER"],
          [0xFFFE, "<noncharacter-FFFE>"],
        ].freeze
        SPACE_CATEGORIES = %w[Zs Zl Zp Cf Mn Cc].freeze

        def self.call(font)
          hmtx = font.table("hmtx")
          hhea = font.table("hhea")
          maxp = font.table("maxp")
          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          mappings = cmap ? cmap.unicode_mappings.sort_by { |cp, _| cp } : []
          reverse = {}
          mappings.each { |cp, gid| reverse[gid] = cp }
          names = GlyphNames.table(font)

          issues = []
          zero_width = []
          hmtx.h_metrics.each_with_index do |metric, gid|
            next unless metric[:advance_width].to_i.zero?
            next if GdefClasses.glyph_class(font, gid) == 3

            cp = reverse[gid]
            next if cp.nil? || cp.zero?
            next if ZERO_WIDTH_CHARS.any? { |zero_cp, _| zero_cp == cp }
            next if SPACE_CATEGORIES.any? { |cat| UnicodeCategories.in_category?(cat, cp) }

            name = names.name(gid)
            next if name == "NULL"

            zero_width << "#{name} (Some(#{cp}))"
          end
          unless zero_width.empty?
            bullets = zero_width.map { |entry| "* #{entry}" }.join("\n")
            issues << issue(severity: :error,
                            message: "The following glyphs had zero advance width:\n\n" \
                                     "#{bullets}",
                            location: "hmtx.advanceWidth")
          end

          ZERO_WIDTH_CHARS.each do |cp, label|
            gid = mappings.assoc(cp)&.last
            next unless gid

            metric = hmtx.metric_for(gid)
            advance = metric ? metric[:advance_width].to_i : 0
            next if advance.zero?

            message = format("U+%<cp>04X %<label>s has non-zero advance " \
                             "width: %<advance>d",
                             cp: cp, label: label, advance: advance)
            issues << issue(severity: :warning, message: message, location: "cmap")
          end
          issues
        end

        def self.code
          :base_has_width
        end
      end
    end
  end
end
