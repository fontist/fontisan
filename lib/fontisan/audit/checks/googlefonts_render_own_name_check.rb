# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # A font family's regular/default style can render its "menu name"
      # (name ID 1) in itself.
      #
      # Port of Fontspector's `googlefonts/render_own_name` check.
      class GooglefontsRenderOwnNameCheck < Check
        def self.call(font)
          name = font.has_table?("name") ? font.table("name") : nil
          family = family_name(name)
          raise "Family name not found" if family.nil?

          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          mappings = cmap ? cmap.unicode_mappings : {}
          missing = family.each_char.reject { |ch| mappings.key?(ch.ord) }
          return [] if missing.empty?

          [issue(severity: :error,
                 message: ".notdef glyphs were found when attempting to render #{family}",
                 location: "name.nameID.1")]
        end

        def self.family_name(name)
          return nil unless name

          name.decode_all_strings
          records = name.name_records.select { |rec| rec.name_id == 1 }
          FontFacts.english_or_first(records)
        end
        private_class_method :family_name

        def self.code
          :"googlefonts/render_own_name"
        end
      end
    end
  end
end
