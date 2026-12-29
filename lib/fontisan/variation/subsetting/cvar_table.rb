# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Reader and axis-pruning writer for the cvar (CVT Variations) table.
      #
      # cvar uses the same tuple variation header format as gvar glyph
      # variation data, but has no glyph offsets or shared tuples array:
      # every tuple carries an embedded peak tuple after the 8-byte header.
      class CvarTable
        HEADER_SIZE = 8
        SHARED_POINT_NUMBERS = 0x8000
        TUPLE_COUNT_MASK = 0x0FFF
        RESERVED_COUNT_BITS = 0x7000

        # @return [String] raw cvar table bytes
        attr_reader :raw

        # @return [Integer]
        attr_reader :major_version, :minor_version, :tuple_variation_count,
                    :data_offset

        # @param raw [String] raw cvar bytes
        def initialize(raw)
          @raw = raw.to_s.b
          if @raw.bytesize < HEADER_SIZE
            raise CorruptedVariationDataError.new(
              table: "cvar", details: "table shorter than header",
            )
          end

          @major_version, @minor_version, @tuple_variation_count,
            @data_offset = @raw.byteslice(0, HEADER_SIZE).unpack("n4")
        end

        # @return [Integer] number of tuple variations
        def tuple_count
          @tuple_variation_count & TUPLE_COUNT_MASK
        end

        # @return [Boolean] true when shared point numbers are present
        def shared_point_numbers?
          (@tuple_variation_count & SHARED_POINT_NUMBERS) != 0
        end

        # Retain only the tuples active on the selected axes.
        #
        # @param axis_selection [AxisSelection]
        # @return [String] rebuilt cvar bytes (empty cvar when no tuple survives)
        def subset(axis_selection)
          return @raw if axis_selection.identity?

          axis_count = axis_selection.old_axis_count
          headers = []
          pos = HEADER_SIZE
          tuple_count.times do
            header, pos = TupleVariationHeader.read(@raw, pos, axis_count)
            unless header.embedded_peak?
              raise CorruptedVariationDataError.new(
                table: "cvar", details: "tuple header lacks embedded peak tuple",
              )
            end

            headers << header
          end

          if @data_offset < pos || @data_offset > @raw.bytesize
            raise CorruptedVariationDataError.new(
              table: "cvar", details: "invalid serialized data offset",
            )
          end

          dpos = @data_offset
          shared_points_raw = nil
          if shared_point_numbers?
            shared_points_raw, dpos = TupleVariationHeader.read_packed_points(@raw, dpos)
          end
          headers.each do |header|
            tuple_end = dpos + header.variation_data_size
            if tuple_end > @raw.bytesize
              raise CorruptedVariationDataError.new(
                table: "cvar", details: "tuple data truncated",
              )
            end

            header.data = @raw.byteslice(dpos, header.variation_data_size)
            dpos = tuple_end
          end

          kept = headers.filter_map { |header| header.project(axis_selection, [], []) }
          return empty_table if kept.empty?

          header_bytes = kept.map(&:to_binary).join
          new_data_offset = HEADER_SIZE + header_bytes.bytesize
          count_out = kept.length |
            (shared_point_numbers? ? SHARED_POINT_NUMBERS : 0) |
            (@tuple_variation_count & RESERVED_COUNT_BITS)

          io = +"".b
          io << [@major_version, @minor_version, count_out, new_data_offset].pack("n4")
          io << header_bytes
          io << (shared_points_raw || "".b)
          kept.each { |header| io << header.data.to_s }
          io
        end

        private

        def empty_table
          [@major_version, @minor_version, 0, HEADER_SIZE].pack("n4")
        end
      end
    end
  end
end
