# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Serializes TrueType simple glyphs (explicit point lists with
      # on-curve flags) into glyf and loca tables.
      #
      # The converter works with exact point lists so gvar tuple point
      # ordering matches the glyf points one-for-one; this writer therefore
      # encodes the points directly instead of round-tripping through the
      # universal Outline command model.
      class TrueTypeGlyphWriter
        ON_CURVE_POINT = 0x01
        X_SHORT_VECTOR = 0x02
        Y_SHORT_VECTOR = 0x04
        REPEAT_FLAG = 0x08
        X_IS_SAME_OR_POSITIVE_X_SHORT = 0x10
        Y_IS_SAME_OR_POSITIVE_Y_SHORT = 0x20

        # One simple glyph outline.
        Glyph = Struct.new(:x, :y, :on_curve, :end_pts, keyword_init: true)

        # Build glyf and loca tables (long loca format).
        #
        # @param glyphs [Array<Glyph>]
        # @return [Array(String, String, Integer)] glyf, loca, loca format
        def self.build_tables(glyphs)
          glyf = +"".b
          offsets = []
          glyphs.each do |glyph|
            offsets << glyf.bytesize
            next if glyph.x.empty?

            data = build_glyph(glyph)
            glyf << data
            padding = (4 - (glyf.bytesize % 4)) % 4
            glyf << ("\x00" * padding) if padding.positive?
          end
          offsets << glyf.bytesize
          loca = offsets.pack("N*")
          [glyf, loca, 1]
        end

        # Build one simple glyph record.
        #
        # @param glyph [Glyph]
        # @return [String] binary glyph data
        def self.build_glyph(glyph)
          count = glyph.end_pts.length
          xs = glyph.x
          ys = glyph.y
          x_min, x_max = xs.minmax
          y_min, y_max = ys.minmax

          data = +"".b
          data << [count, x_min, y_min, x_max, y_max].pack("s>5")
          data << glyph.end_pts.pack("n*")
          data << [0].pack("n") # instructionLength
          data << encode_flags_and_coordinates(glyph)
          data
        end

        # Encode flags and coordinate delta streams.
        def self.encode_flags_and_coordinates(glyph)
          xs = glyph.x
          ys = glyph.y
          flags = []
          x_bytes = +"".b
          y_bytes = +"".b
          prev_x = 0
          prev_y = 0

          xs.each_with_index do |x, index|
            y = ys[index]
            dx = x - prev_x
            dy = y - prev_y
            flag = glyph.on_curve[index] ? ON_CURVE_POINT : 0

            if dx.zero?
              flag |= X_IS_SAME_OR_POSITIVE_X_SHORT
            elsif dx >= -255 && dx <= 255
              flag |= X_SHORT_VECTOR
              if dx.positive?
                flag |= X_IS_SAME_OR_POSITIVE_X_SHORT
                x_bytes << dx.chr
              else
                x_bytes << (-dx).chr
              end
            else
              x_bytes << [dx].pack("s>")
            end

            if dy.zero?
              flag |= Y_IS_SAME_OR_POSITIVE_Y_SHORT
            elsif dy >= -255 && dy <= 255
              flag |= Y_SHORT_VECTOR
              if dy.positive?
                flag |= Y_IS_SAME_OR_POSITIVE_Y_SHORT
                y_bytes << dy.chr
              else
                y_bytes << (-dy).chr
              end
            else
              y_bytes << [dy].pack("s>")
            end

            flags << flag
            prev_x = x
            prev_y = y
          end

          compress_flags(flags) + x_bytes + y_bytes
        end

        # Run-length compress the flags with the repeat flag.
        def self.compress_flags(flags)
          data = +"".b
          index = 0
          while index < flags.length
            flag = flags[index]
            count = 1
            while index + count < flags.length && flags[index + count] == flag &&
                count < 256
              count += 1
            end
            if count > 1
              data << (flag | REPEAT_FLAG).chr
              data << (count - 1).chr
              index += count
            else
              data << flag.chr
              index += 1
            end
          end
          data
        end

        private_class_method :build_glyph, :encode_flags_and_coordinates,
                             :compress_flags
      end
    end
  end
end
