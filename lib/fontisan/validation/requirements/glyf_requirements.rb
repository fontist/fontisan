# frozen_string_literal: true

module Fontisan
  module Validation
    module Requirements
      # Shared `glyf`/`loca` handling for the semantic glyf requirements.
      # Mirrors the `glyf` evaluators in
      # `crates/fontisan/src/validation/evaluate.rs` (the parse quirks are the
      # `Tables::Loca` / `Tables::Glyf` model's).
      class GlyfRequirement < Requirement
        protected

        # nil: the font has no glyf outlines (or no loca to read them through)
        # and the rule is skipped; :unreadable: glyf/loca/head/maxp failed to
        # parse; else [glyf, loca, head, maxp].
        def glyf_outlines(font)
          return nil unless font.has_table?("glyf") && font.has_table?("loca")

          head = font.table("head")
          maxp = font.table("maxp")
          return :unreadable if head.nil? || maxp.nil?

          glyf = font.table("glyf")
          loca = font.table("loca")
          return nil if glyf.nil? || loca.nil?

          unless loca.parsed?
            loca.parse_with_context(head.index_to_loc_format, maxp.num_glyphs)
          end
          [glyf, loca, head, maxp]
        rescue StandardError
          :unreadable
        end

        def unreadable_issue
          [issue("glyf table cannot be read", location: "glyf")]
        end

        # The 10-byte glyph header for `gid`: nil for an empty glyph,
        # :unreadable for a glyph shorter than the header (or out of range),
        # otherwise a Hash of num_contours and the bounding box. The slice is
        # clamped to the glyf table, as the Rust model clamps it.
        def glyf_header(glyf, loca, gid)
          offset = loca.offset_for(gid)
          size = loca.size_of(gid)
          return nil if offset.nil? || size.nil? || size.zero?

          data = glyf.raw_data[offset, size].to_s
          return nil if data.empty?
          return :unreadable if data.bytesize < 10

          {
            num_contours: to_signed_16(data[0, 2].unpack1("n")),
            x_min: to_signed_16(data[2, 2].unpack1("n")),
            y_min: to_signed_16(data[4, 2].unpack1("n")),
            x_max: to_signed_16(data[6, 2].unpack1("n")),
            y_max: to_signed_16(data[8, 2].unpack1("n")),
          }
        rescue StandardError
          :unreadable
        end

        def to_signed_16(value)
          value > 0x7FFF ? value - 0x10000 : value
        end
      end

      # `glyf_accessible`: every glyph parses (glyf fonts only).
      class GlyfAccessibleRequirement < GlyfRequirement
        def evaluate(font)
          ctx = glyf_outlines(font)
          return [] if ctx.nil?
          return unreadable_issue if ctx == :unreadable

          glyf, loca, head, maxp = ctx
          maxp.num_glyphs.times do |gid|
            header = glyf_header(glyf, loca, gid)
            if header == :unreadable
              return [issue("glyph #{gid} is not accessible", location: "glyf")]
            end
            next if header.nil?

            begin
              glyf.glyph_for(gid, loca, head)
            rescue StandardError
              return [issue("glyph #{gid} is not accessible", location: "glyf")]
            end
          end
          []
        end
      end

      # `glyf_no_clipping`: every non-empty glyph's bounding box lies inside
      # the `head` bounding box.
      class GlyfNoClippingRequirement < GlyfRequirement
        def evaluate(font)
          ctx = glyf_outlines(font)
          return [] if ctx.nil?
          return unreadable_issue if ctx == :unreadable

          glyf, loca, head, maxp = ctx
          maxp.num_glyphs.times do |gid|
            header = glyf_header(glyf, loca, gid)
            return unreadable_issue if header == :unreadable
            next if header.nil?

            inside = header[:x_min] >= head.x_min &&
              header[:y_min] >= head.y_min &&
              header[:x_max] <= head.x_max &&
              header[:y_max] <= head.y_max
            next if inside

            return [issue(
              "glyph #{gid} bounding box (#{header[:x_min]}, #{header[:y_min]}, " \
              "#{header[:x_max]}, #{header[:y_max]}) is outside the head " \
              "bounding box (#{head.x_min}, #{head.y_min}, #{head.x_max}, #{head.y_max})",
              location: "glyf",
            )]
          end
          []
        end
      end

      # `glyf_valid_contours`: every simple glyph's contour count is
      # non-negative (a `numberOfContours` below -1 is invalid).
      class GlyfValidContoursRequirement < GlyfRequirement
        def evaluate(font)
          ctx = glyf_outlines(font)
          return [] if ctx.nil?
          return unreadable_issue if ctx == :unreadable

          glyf, loca, _head, maxp = ctx
          maxp.num_glyphs.times do |gid|
            header = glyf_header(glyf, loca, gid)
            return unreadable_issue if header == :unreadable
            next if header.nil?
            next if header[:num_contours] >= -1

            return [issue("glyph #{gid} has invalid numberOfContours #{header[:num_contours]}",
                          location: "glyf")]
          end
          []
        end
      end
    end
  end
end
