# frozen_string_literal: true

module Fontisan
  module Ufo
    module Compile
      # Builds the TrueType `glyf` + `loca` tables. Each glyph's
      # outline is delta-encoded into the glyf table; loca is the
      # offset index.
      #
      # For OTF output this module is NOT used — CFF takes its place.
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/glyf
      module GlyfLoca
        # Flag bits (simple glyph)
        FLAG_ON_CURVE       = 0x01
        FLAG_X_SHORT        = 0x02
        FLAG_Y_SHORT        = 0x04
        FLAG_REPEAT         = 0x08
        FLAG_X_IS_POSITIVE  = 0x10 # only meaningful if FLAG_X_SHORT
        FLAG_Y_IS_POSITIVE  = 0x20 # only meaningful if FLAG_Y_SHORT
        FLAG_OVERLAP_SIMPLE = 0x40

        # @param _font [Fontisan::Ufo::Font]
        # @param glyphs [Array<Fontisan::Ufo::Glyph>] in gid order
        # @return [Hash<String, String>] {"glyf" => bytes, "loca" => bytes}
        def self.build(_font, glyphs:)
          name_to_gid = {}
          glyphs.each_with_index { |g, i| name_to_gid[g.name] = i }

          glyf_bytes = +""
          offsets = [0]

          glyphs.each do |glyph|
            glyf_bytes << encode_glyph(glyph, name_to_gid)
            glyf_bytes << "\x00" while glyf_bytes.bytesize.odd? # 2-byte align
            offsets << glyf_bytes.bytesize
          end

          # Choose loca format based on the largest offset.
          use_long = offsets.max > 0x1FFFE # 2 × uint16 max
          loca_bytes =
            if use_long
              offsets.pack("N*")
            else
              offsets.map { |o| o / 2 }.pack("n*")
            end

          { "glyf" => glyf_bytes, "loca" => loca_bytes,
            :loca_format => use_long ? 1 : 0 }
        end

        # Encode a single glyph into glyf bytes. Empty glyphs (no
        # contours, no components) produce zero bytes per spec.
        def self.encode_glyph(glyph, name_to_gid = {})
          return "" if glyph.contours.empty? && glyph.components.empty?
          return encode_composite(glyph, name_to_gid) if glyph.composite?

          encode_simple(glyph)
        end

        # Encode a simple (non-composite) glyph.
        def self.encode_simple(glyph)
          bbox = glyph.bbox
          header = [
            glyph.contours.size, # numberOfContours (int16)
            bbox.x_min.to_i, bbox.y_min.to_i,
            bbox.x_max.to_i, bbox.y_max.to_i
          ].pack("nnnnn")
          # NB: pack 'n' for int16 truncates negatives to unsigned 16-bit
          # two's complement — which is what OpenType wants.

          # endPtsOfContours (uint16[numContours])
          end_points = +""
          point_count = 0
          glyph.contours.each do |contour|
            point_count += contour.points.size
            end_points << [point_count - 1].pack("n")
          end

          # instructions (TrueType hint bytecode, length-prefixed)
          instructions = (glyph.tt_instructions || "".b).b
          encoded_instructions = [instructions.bytesize].pack("n") + instructions

          flags, x_bytes, y_bytes = encode_points(glyph.contours)

          header + end_points + encoded_instructions + flags + x_bytes + y_bytes
        end

        # Encode all points across contours into (flags, x_bytes, y_bytes).
        # Per OpenType spec:
        #   - SHORT bit set + POSITIVE bit set  → 1-byte positive value
        #   - SHORT bit set + POSITIVE bit clear → 1-byte negative value
        #   - SHORT bit clear + POSITIVE bit set → delta is 0 (no bytes)
        #   - SHORT bit clear + POSITIVE bit clear → 2-byte signed value
        def self.encode_points(contours)
          flags = +""
          x_bytes = +""
          y_bytes = +""

          prev_x = 0
          prev_y = 0
          contours.flat_map(&:points).each do |point|
            dx = point.x.to_i - prev_x
            dy = point.y.to_i - prev_y

            flag = point.on_curve? ? FLAG_ON_CURVE : 0

            # X coordinate
            if dx.zero?
              flag |= FLAG_X_IS_POSITIVE # "same as previous" — no bytes
            elsif dx.between?(-255, 255)
              flag |= FLAG_X_SHORT
              flag |= FLAG_X_IS_POSITIVE if dx.positive?
              x_bytes << [dx.abs].pack("C")
            else
              # SHORT not set, POSITIVE not set → 2-byte signed
              x_bytes << [dx & 0xFFFF].pack("n")
            end

            # Y coordinate
            if dy.zero?
              flag |= FLAG_Y_IS_POSITIVE # "same as previous" — no bytes
            elsif dy.between?(-255, 255)
              flag |= FLAG_Y_SHORT
              flag |= FLAG_Y_IS_POSITIVE if dy.positive?
              y_bytes << [dy.abs].pack("C")
            else
              y_bytes << [dy & 0xFFFF].pack("n")
            end

            flags << [flag].pack("C")
            prev_x = point.x.to_i
            prev_y = point.y.to_i
          end

          [flags, x_bytes, y_bytes]
        end

        # Composite glyph encoding per OpenType spec section 5.6.
        # Emits a compound glyph record with one component entry per
        # UFO component reference. Each component's base glyph name is
        # resolved to a compiled GID via the name_to_gid map.
        #
        # Transform encoding:
        #   - identity transform → no transform flags
        #   - uniform scale (a=d, b=c=0) → WE_HAVE_A_SCALE (1 F2Dot14)
        #   - non-uniform scale (b=c=0, a≠d) → WE_HAVE_AN_X_AND_Y_SCALE (2 F2Dot14)
        #   - full 2×2 → WE_HAVE_A_TWO_BY_TWO (4 F2Dot14)
        def self.encode_composite(glyph, name_to_gid)
          header = [-1, 0, 0, 0, 0].pack("s>n4")
          instructions = (glyph.tt_instructions || "".b).b
          has_instructions = instructions.bytesize.positive?

          body = +""
          components = glyph.components
          components.each_with_index do |comp, idx|
            gid = name_to_gid[comp.base_glyph]
            next unless gid

            flags = 0x0002 # ARGS_ARE_XY_VALUES (always for UFO)

            dx = comp.transformation ? comp.transformation.e.to_i : 0
            dy = comp.transformation ? comp.transformation.f.to_i : 0

            flags |= 0x0001 if dx < -128 || dx > 127 || dy < -128 || dy > 127

            t = comp.transformation
            if t && !t.identity?
              flags |= if t.b.zero? && t.c.zero? && (t.a - t.d).abs < 1e-6
                0x0008 # WE_HAVE_A_SCALE
                       elsif t.b.zero? && t.c.zero?
                0x0040 # WE_HAVE_AN_X_AND_Y_SCALE
                       else
                0x0080 # WE_HAVE_A_TWO_BY_TWO
                       end
            end

            flags |= 0x0020 if idx < components.size - 1 # MORE_COMPONENTS
            flags |= 0x0100 if idx == components.size - 1 && has_instructions

            body << [flags, gid].pack("n*")

            body << if (flags & 0x0001).zero?
              [dx, dy].pack("cc")
                    else
              [dx, dy].pack("s>s>")
                    end

            if flags & 0x0008 != 0
              body << [to_f2dot14(t.a)].pack("s>")
            elsif flags & 0x0040 != 0
              body << [to_f2dot14(t.a), to_f2dot14(t.d)].pack("s>s>")
            elsif flags & 0x0080 != 0
              body << [to_f2dot14(t.a), to_f2dot14(t.b),
                       to_f2dot14(t.c), to_f2dot14(t.d)].pack("s>4")
            end
          end

          if has_instructions
            body << [instructions.bytesize].pack("n")
            body << instructions
          end

          header + body
        end

        # Encode a float as F2Dot14 (2 integer + 14 fractional bits).
        def self.to_f2dot14(value)
          (value * 16_384).round
        end
        private_class_method :encode_glyph, :encode_simple, :encode_points,
                             :encode_composite, :to_f2dot14
      end
    end
  end
end
