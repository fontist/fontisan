# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Letters in the cmap must map to glyphs with ink.
      #
      # Port of Fontspector's `empty_letters` check.
      class EmptyLettersCheck < Check
        INVISIBLE_LETTERS = [0x115F, 0x1160, 0x3164, 0xFFA0].freeze

        def self.call(font)
          return [] if FontFacts.unsupported_outlines?(font)

          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          mappings = cmap ? cmap.unicode_mappings.sort_by { |cp, _| cp } : []
          names = GlyphNames.table(font)
          accessor = GlyphAccessor.new(font)
          empties = []
          blank_hangul = 0
          mappings.each do |cp, gid|
            blank = !FontFacts.glyph_has_ink?(font, gid, accessor)
            if UnicodeCategories.blank_hangul?(cp) && blank
              blank_hangul += 1
              next
            end
            next if INVISIBLE_LETTERS.include?(cp)
            next unless UnicodeCategories.letter?(cp)
            next unless blank

            name = names.name_for_codepoint(cmap, cp, synthesize: true)
            empties << [cp, name]
          end

          issues = []
          unless empties.empty?
            messages = empties.map do |cp, name|
              format("U+%<cp>04X should be visible, but its glyph " \
                     "('%<name>s') is empty.", cp: cp, name: name)
            end
            issues << issue(severity: :error,
                            message: bullet_list(messages),
                            location: "cmap")
          end
          if blank_hangul.positive?
            issues << issue(severity: :warning,
                            message: "Found #{blank_hangul} empty hangul glyph(s).",
                            location: "cmap")
          end
          issues
        end

        def self.bullet_list(messages)
          messages.map { |message| "* #{message}" }.join("\n")
        end
        private_class_method :bullet_list

        def self.code
          :empty_letters
        end
      end
    end
  end
end
