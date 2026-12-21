# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Duplicate glyph names prevent font installation on macOS; the post
      # table's glyph name list must not repeat a name.
      #
      # Port of Fontspector's `unique_glyphnames` check.
      class UniqueGlyphnamesCheck < Check
        def self.call(font)
          post = font.has_table?("post") ? font.table("post") : nil
          return [] unless post

          names = post.glyph_names
          return [] if names.empty?

          duplicates = []
          seen = {}
          names.each do |name|
            if seen.key?(name)
              duplicates << name
            else
              seen[name] = true
            end
          end
          return [] if duplicates.empty?

          [issue(severity: :error,
                 message: "These glyph names occur more than once:\n\n" \
                          "#{bullet_list(duplicates)}",
                 location: "post.glyphNames")]
        end

        def self.bullet_list(items)
          items.map { |item| "* #{item}" }.join("\n")
        end
        private_class_method :bullet_list

        def self.code
          :unique_glyphnames
        end
      end
    end
  end
end
