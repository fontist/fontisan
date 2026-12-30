# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The dotted circle (U+25CC) should be present for fonts with
      # nonspacing marks and should attach every mark that attaches to a
      # base glyph.
      #
      # Port of Fontspector's `dotted_circle` check.
      class DottedCircleCheck < Check
        DOTTED_CIRCLE = 0x25CC
        MARK_CLASS = 3
        INDIC_SCRIPT_TAGS = %w[
          beng bng2 deva dev2 gujr gjr2 guru gur2 knda knd2 mlym mlm2 orya
          ory2 sinh taml tml2 telu tel2
        ].freeze
        USE_SCRIPT_TAGS = [
          "adlm", "ahom", "bali", "batk", "bhks", "brah", "bugi", "buhd",
          "cakm", "cham", "chrs", "cpmn", "diak", "dogr", "dupl", "egyp",
          "elym", "gong", "gonm", "gran", "hano", "hmng", "hmnp", "java",
          "kali", "kawi", "khar", "khoj", "kits", "kthi", "lana", "lepc",
          "limb", "mahj", "maka", "mand", "mani", "marc", "medf", "modi",
          "mong", "mtei", "mult", "nagm", "nand", "newa", "nko ", "ougr",
          "phag", "phlp", "plrd", "rjng", "rohg", "saur", "shrd", "sidd",
          "sind", "sogd", "sogo", "soyo", "sund", "sylo", "tagb", "takr",
          "tale", "tavt", "tfng", "tglg", "tibt", "tirh", "tnsa", "toto",
          "vith", "wcho", "yezi", "zanb"
        ].freeze
        COMPLEX_TAGS = (INDIC_SCRIPT_TAGS + USE_SCRIPT_TAGS +
                        %w[khmr mymr]).map(&:b).freeze

        def self.call(font)
          mappings = OutlineGeometry.unicode_mappings(font)
          by_cp = mappings.to_h
          mapped = {}
          mappings.each { |pair| mapped[pair[1]] = true }
          classes = GdefClasses.glyph_classes(font)
          maxp = font.has_table?("maxp") ? font.table("maxp") : nil
          hmtx = font.has_table?("hmtx") ? font.table("hmtx") : nil
          return [] unless maxp && hmtx

          parse_hmtx(font, hmtx)
          nonspacing = []
          maxp.num_glyphs.to_i.times do |gid|
            next unless classes.fetch(gid, 0) == MARK_CLASS
            next unless mapped[gid]
            next unless advance_width(hmtx, gid).zero?

            nonspacing << gid
          end
          return [] if nonspacing.empty?

          dotted = by_cp[DOTTED_CIRCLE]
          if dotted
            does_attach, attachments = LayoutData.mark_base_attachments(font)
            dc_marks = attachments[dotted] || {}
            unattached = nonspacing.select do |gid|
              does_attach[gid] && !dc_marks[gid]
            end
            return [] if unattached.empty?

            names = GlyphNames.table(font)
            bullets = unattached.map { |gid| "* #{names.name(gid)}" }
            return [issue(
              severity: :error,
              message: "The following glyphs could not be attached to the " \
                       "dotted circle glyph:\n\n#{bullets.join("\n")}",
              location: "GPOS.lookups",
            )]
          end

          if complex_shaper_font?(font)
            [issue(
              severity: :error,
              message: "No dotted circle glyph present and font uses a " \
                       "complex shaper",
              location: "cmap",
            )]
          else
            [issue(
              severity: :warning,
              message: "No dotted circle glyph present",
              location: "cmap",
            )]
          end
        end

        def self.parse_hmtx(font, hmtx)
          return if hmtx.parsed?

          hhea = font.has_table?("hhea") ? font.table("hhea") : nil
          maxp = font.has_table?("maxp") ? font.table("maxp") : nil
          return unless hhea && maxp

          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs)
        end
        private_class_method :parse_hmtx

        def self.advance_width(hmtx, gid)
          return 0 unless hmtx.parsed?

          metric = hmtx.metric_for(gid)
          metric ? metric[:advance_width].to_i : 0
        rescue StandardError
          0
        end
        private_class_method :advance_width

        def self.complex_shaper_font?(font)
          tags = LayoutData.script_tags(font, "GSUB") +
            LayoutData.script_tags(font, "GPOS")
          tags.any? { |tag| COMPLEX_TAGS.include?(tag.b) }
        end
        private_class_method :complex_shaper_font?

        def self.code
          :dotted_circle
        end
      end
    end
  end
end
