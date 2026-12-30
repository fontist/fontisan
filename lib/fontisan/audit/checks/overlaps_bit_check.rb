# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Glyphs whose outlines contain overlapping paths must have the glyf
      # overlap flag set (and glyphs without overlaps must not).
      #
      # Port of Fontspector's `overlaps_bit` check. For variable fonts only
      # the default instance is classified (Fontspector also walks the gvar
      # masters).
      class OverlapsBitCheck < Check
        OVERLAP_SIMPLE = 0x40

        def self.call(font)
          extractor = font.has_table?("glyf") ? OutlineExtractor.new(font) : nil
          has_glyf = font.has_table?("glyf")
          accessor = has_glyf ? GlyphAccessor.new(font) : nil
          names = GlyphNames.table(font)
          reverse = OutlineGeometry.reverse_codepoints(
            OutlineGeometry.unicode_mappings(font),
          )
          should_set = []
          should_clear = []
          OutlineGeometry.glyph_count(font).times do |gid|
            contours = OutlineGeometry.contours(font, gid, extractor: extractor)
            any_overlap = OutlineGeometry.glyph_overlaps?(contours)
            bit = overlap_bit?(accessor, gid)
            name = OutlineGeometry.name_with_codepoint(
              names.name(gid), reverse, gid
            )
            if any_overlap && !bit
              should_set << name
            elsif !any_overlap && bit
              should_clear << name
            end
          end

          issues = []
          unless should_set.empty?
            issues << issue(
              severity: :warning,
              message: "The following glyphs have overlaps but the overlaps " \
                       "bit is not set:\n#{bullet_list(should_set)}",
              location: "glyf",
            )
          end
          unless should_clear.empty?
            issues << issue(
              severity: :warning,
              message: "The following glyphs do not have overlaps but the " \
                       "overlaps bit is set:\n#{bullet_list(should_clear)}",
              location: "glyf",
            )
          end
          issues
        end

        # Whether the glyf glyph's overlap flag is set: OVERLAP_SIMPLE on the
        # first point flag for simple glyphs, OVERLAP_COMPOUND on any
        # component for composites (CFF glyphs have no overlap bit).
        def self.overlap_bit?(accessor, gid)
          return false unless accessor

          glyph = begin
            accessor.glyph_for_id(gid)
          rescue StandardError
            nil
          end
          return false unless glyph

          if glyph.compound?
            glyph.components.any?(&:overlap?)
          elsif glyph.simple?
            flags = glyph.flags
            !flags.nil? && !flags.empty? && (flags[0] & OVERLAP_SIMPLE) != 0
          else
            false
          end
        rescue StandardError
          false
        end
        private_class_method :overlap_bit?

        def self.bullet_list(items)
          items.map { |item| "* #{item}" }.join("\n")
        end
        private_class_method :bullet_list

        def self.code
          :overlaps_bit
        end
      end
    end
  end
end
