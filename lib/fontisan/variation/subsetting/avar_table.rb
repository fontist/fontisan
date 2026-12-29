# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Reader and axis-pruning writer for the avar (Axis Variations) table.
      #
      # avar v1 layout:
      #   uint16 majorVersion, minorVersion, reserved
      #   uint16 axisCount
      #   SegmentMaps axisSegmentMaps[axisCount]
      #     uint16 positionMapCount
      #     AxisValueMap positionMap[positionMapCount]  (2 x F2DOT14)
      class AvarTable
        HEADER_SIZE = 8

        # @return [String] raw avar table bytes
        attr_reader :raw

        # @return [Integer]
        attr_reader :major_version, :minor_version, :reserved, :axis_count

        # @param raw [String] raw avar bytes
        def initialize(raw)
          @raw = raw.to_s.b
          if @raw.bytesize < HEADER_SIZE
            raise CorruptedVariationDataError.new(
              table: "avar", details: "table shorter than header",
            )
          end

          @major_version, @minor_version, @reserved, @axis_count =
            @raw.byteslice(0, HEADER_SIZE).unpack("n4")
        end

        # @return [Array<Array<Array<Float>>>] per-axis [from, to] pairs
        def segments
          @segments ||= begin
            pos = HEADER_SIZE
            Array.new(@axis_count) do
              count = u16(pos)
              pos += 2
              Array.new(count) do
                from, to = @raw.byteslice(pos, 4).unpack("s>s>")
                pos += 4
                [from / 16384.0, to / 16384.0]
              end
            end
          end
        end

        # Retain segment maps for the axes at +keep_indices+.
        #
        # @param keep_indices [Array<Integer>] source axis indices to keep
        # @return [String] raw subset avar bytes
        def subset_axes(keep_indices)
          keep = keep_indices.uniq.sort
          return @raw if keep == (0...@axis_count).to_a

          unless @major_version == 1
            raise SubsettingError,
                  "Cannot prune avar version #{@major_version}.#{@minor_version}"
          end

          if keep.empty?
            raise SubsettingError, "Cannot subset avar to zero axes"
          end

          maps = axis_segment_bytes
          header = [@major_version, @minor_version, @reserved, keep.length].pack("n4")
          header + keep.map { |i| maps[i] }.join
        end

        private

        def axis_segment_bytes
          pos = HEADER_SIZE
          Array.new(@axis_count) do
            start = pos
            count = u16(pos)
            pos += 2 + (count * 4)
            @raw.byteslice(start, pos - start)
          end
        end

        def u16(pos)
          @raw.byteslice(pos, 2).to_s.unpack1("n")
        end
      end
    end
  end
end
