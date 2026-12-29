# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Lcaron, dcaron, lcaron and tcaron must not be composed with apostrophe,
      # comma or caron marks.
      #
      # Port of Fontspector's `alt_caron` check.
      class AltCaronCheck < Check
        CARON_CODEPOINTS = [0x013D, 0x010F, 0x013E, 0x0165].freeze
        WRONG_CARON_MARKS = [0x02C7, 0x030C].freeze
        BAD_CARON_MARKS = [0x002C, 0x2019, 0x201A, 0x0027].freeze

        def self.call(font)
          return [] unless font.has_table?("glyf")
          return [] unless font.has_table?("cmap")

          cmap = font.table("cmap")
          mappings = cmap.unicode_mappings
          names = GlyphNames.table(font)
          name_to_codepoint = {}
          mappings.sort_by { |cp, _| cp }.each do |cp, gid|
            name_to_codepoint[names.name(gid)] = cp
          end

          accessor = GlyphAccessor.new(font)
          issues = []
          CARON_CODEPOINTS.each do |caron|
            gid = mappings[caron]
            next unless gid

            glyph = begin
              accessor.glyph_for_id(gid)
            rescue StandardError
              nil
            end
            next unless glyph

            name = names.name(gid)
            unless glyph.compound?
              issues << issue(
                severity: :warning,
                message: "#{name} is decomposed and therefore could not be checked. " \
                         "Please check manually.",
                location: "glyf",
              )
              next
            end
            components = glyph.components || []
            if components.length == 1
              issues << issue(
                severity: :warning,
                message: "#{name} is composed of a single component and therefore " \
                         "could not be checked. Please check manually.",
                location: "glyf",
              )
              next
            end
            components.each do |component|
              comp_name = mangle_name(names.name(component.glyph_index))
              cp = name_to_codepoint[comp_name]
              next unless cp
              next unless BAD_CARON_MARKS.include?(cp) || WRONG_CARON_MARKS.include?(cp)

              severity = BAD_CARON_MARKS.include?(cp) ? :warning : :error
              issues << issue(severity: severity,
                              message: "#{name} uses component: #{comp_name}",
                              location: "glyf")
            end
          end
          issues
        end

        def self.mangle_name(name)
          name.gsub(".case", "").gsub(".uc", "").gsub(".sc", "")
        end
        private_class_method :mangle_name

        def self.code
          :alt_caron
        end
      end
    end
  end
end
