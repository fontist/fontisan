# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Builds a gvar table from per-glyph tuple deltas.
      #
      # Each tuple carries an embedded peak tuple (and an intermediate
      # start/end tuple when the region is not the implied default-to-peak
      # triangle) and deltas for every glyph point plus the four phantom
      # points. No shared tuples or point-number lists are emitted: delta
      # runs cover all points in glyph order, which keeps the encoder simple
      # and matches how the tuples are reconstructed from CFF2.
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/gvar
      class GvarTableWriter
        SHARED_POINT_NUMBERS = 0x8000
        EMBEDDED_PEAK_TUPLE = 0x8000
        INTERMEDIATE_REGION = 0x4000
        PRIVATE_POINT_NUMBERS = 0x2000
        LONG_OFFSETS = 0x0001
        HEADER_SIZE = 20
        MAX_RUN = 64

        # A single zero byte encodes "all glyph points" as the point number
        # list (the tuple's private point numbers).
        ALL_POINTS = "\x00".b.freeze

        # One tuple for a glyph: region plus full x/y delta arrays
        # (outline points followed by four phantom points).
        Tuple = Struct.new(:region, :dx, :dy, keyword_init: true)

        # Build a gvar table.
        #
        # @param axis_count [Integer]
        # @param glyph_count [Integer]
        # @param tuples_by_glyph [Array<Array<Tuple>>] tuples per glyph id
        # @return [String] gvar table bytes
        def self.build(axis_count:, glyph_count:, tuples_by_glyph:)
          new(axis_count, glyph_count, tuples_by_glyph).build
        end

        # @param axis_count [Integer]
        # @param glyph_count [Integer]
        # @param tuples_by_glyph [Array<Array<Tuple>>]
        def initialize(axis_count, glyph_count, tuples_by_glyph)
          @axis_count = axis_count
          @glyph_count = glyph_count
          @tuples_by_glyph = tuples_by_glyph
        end

        # @return [String] gvar table bytes
        def build
          blobs = Array.new(@glyph_count) do |glyph_id|
            serialize_glyph(@tuples_by_glyph[glyph_id] || [])
          end

          offsets = [0]
          blobs.each { |blob| offsets << offsets.last + blob.bytesize }
          array_offset = HEADER_SIZE + (offsets.length * 4)

          header = [1, 0, @axis_count, 0, 0, @glyph_count,
                    LONG_OFFSETS, array_offset].pack("nnnnNnnN")
          header + offsets.pack("N*") + blobs.join
        end

        private

        # Serialize one glyph's variation data (empty for glyphs that do not
        # vary).
        def serialize_glyph(tuples)
          return "".b if tuples.empty?

          headers = +""
          data = +""
          tuples.each do |tuple|
            # All points (outline + phantoms) are varied: the private point
            # list is the single zero byte meaning "all points".
            packed = ALL_POINTS + pack_deltas(tuple.dx) + pack_deltas(tuple.dy)
            region = tuple.region
            flags = EMBEDDED_PEAK_TUPLE | PRIVATE_POINT_NUMBERS
            intermediate = !region.implied?
            flags |= INTERMEDIATE_REGION if intermediate

            header = [packed.bytesize, flags].pack("nn")
            header << region.peak.map { |value| f2dot14(value) }.pack("s>*")
            if intermediate
              header << region.start.map { |value| f2dot14(value) }.pack("s>*")
              header << region.finish.map { |value| f2dot14(value) }.pack("s>*")
            end
            headers << header
            data << packed
          end

          data_offset = 4 + headers.bytesize
          if data_offset > 0xFFFF
            raise Fontisan::VariationConversionError,
                  "gvar glyph headers exceed the uint16 dataOffset"
          end

          [tuples.length, data_offset].pack("nn") + headers + data
        end

        # Pack a delta run list (OpenType gvar packed deltas): runs of up to
        # 64 values, each run all zero (0x80), int16 words (0x40), or int8
        # bytes (0x00); the low six bits store run length - 1.
        def pack_deltas(values)
          output = String.new(encoding: Encoding::BINARY)
          index = 0
          length = values.length
          while index < length
            value = values[index]
            validate_delta!(value)
            run = 1
            if value.zero?
              run += 1 while index + run < length && run < MAX_RUN &&
                  values[index + run].zero?
              output << (0x80 | (run - 1)).chr
            elsif value.between?(-128, 127)
              while index + run < length && run < MAX_RUN
                next_value = values[index + run]
                break if next_value.zero?
                break unless next_value.between?(-128, 127)

                run += 1
              end
              output << (run - 1).chr
              output << values[index, run].pack("c*")
            else
              while index + run < length && run < MAX_RUN
                next_value = values[index + run]
                break if next_value.zero?

                run += 1
              end
              validate_run!(values[index, run])
              output << (0x40 | (run - 1)).chr
              output << values[index, run].pack("s>*")
            end
            index += run
          end
          output
        end

        # Validate one delta fits int16.
        def validate_delta!(value)
          return if value >= -32_768 && value <= 32_767

          raise Fontisan::VariationConversionError,
                "gvar delta #{value} cannot be stored as int16"
        end

        # Validate every value of a word run fits int16.
        def validate_run!(values)
          values.each { |value| validate_delta!(value) }
        end

        # Quantize to F2DOT14.
        def f2dot14(value)
          (value.to_f * 16_384).round.clamp(-16_384, 16_384)
        end
      end
    end
  end
end
