# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Reads cvar (CVT Variations) tuple variations and evaluates the delta
      # for each CVT entry at a normalized location.
      class CvarReader
        SHARED_POINTS = 0x8000
        COUNT_MASK = 0x0FFF
        EMBEDDED_PEAK = 0x8000
        INTERMEDIATE = 0x4000
        PRIVATE_POINTS = 0x2000
        INDEX_MASK = 0x0FFF

        # @param data [String] raw cvar table
        # @param axis_count [Integer] number of fvar axes
        def initialize(data, axis_count)
          @data = data
          @axis_count = axis_count
        end

        # Evaluate every tuple variation at +norm+ and sum its deltas per CVT
        # entry.
        #
        # @param norm [Array<Float>] normalized coordinates (fvar order)
        # @param cvt_count [Integer] number of CVT entries
        # @return [Array<Float>] accumulated delta per CVT entry
        def deltas(norm, cvt_count)
          return Array.new(cvt_count, 0.0) if cvt_count <= 0

          count_field, data_offset = @data[4, 4].unpack("nn")
          headers = parse_headers(count_field & COUNT_MASK)
          data_pos = data_offset
          shared_points = []
          if count_field.anybits?(SHARED_POINTS)
            shared_points, data_pos = read_points(data_pos, cvt_count)
          end

          totals = Array.new(cvt_count, 0.0)
          headers.each do |size, index, peak, start, finish|
            tuple_end = data_pos + size
            scalar = TupleScalar.scalar(peak, start, finish, norm)
            next data_pos = tuple_end if scalar.zero?

            points = shared_points
            points, data_pos = read_points(data_pos, cvt_count) if index.anybits?(PRIVATE_POINTS)
            values, data_pos = read_deltas(data_pos, points.size)
            points.each_with_index do |point, i|
              next if point >= cvt_count || point.negative?

              totals[point] += scalar * values[i] if values[i]
            end
            data_pos = tuple_end
          end
          totals
        end

        private

        def parse_headers(count)
          pos = 8
          Array.new(count) do
            size, index = @data[pos, 4].unpack("nn")
            pos += 4
            peak, start, finish = parse_tuple_coordinates(index, pos)
            pos = skip_tuple_coordinates(pos, index)
            [size, index, peak, start, finish]
          end
        end

        def parse_tuple_coordinates(index, pos)
          if index.anybits?(EMBEDDED_PEAK)
            peak = read_coord(pos)
            pos += @axis_count * 2
          else
            peak = Array.new(@axis_count, 0.0)
          end
          if index.anybits?(INTERMEDIATE)
            start = read_coord(pos)
            pos += @axis_count * 2
            finish = read_coord(pos)
          else
            start = finish = nil
          end
          [peak, start, finish]
        end

        def skip_tuple_coordinates(pos, index)
          pos += @axis_count * 2 if index.anybits?(EMBEDDED_PEAK)
          pos += @axis_count * 4 if index.anybits?(INTERMEDIATE)
          pos
        end

        def read_coord(pos)
          @data[pos, @axis_count * 2].unpack("s>*").map { |v| v / 16384.0 }
        end

        # Return [points, new_pos]; a zero count means every CVT entry.
        def read_points(pos, cvt_count)
          count = @data.getbyte(pos)
          pos += 1
          if count.anybits?(0x80)
            count = ((count & 0x7F) << 8) | @data.getbyte(pos)
            pos += 1
          end
          return [(0...cvt_count).to_a, pos] if count.zero?

          points = []
          last = 0
          while points.size < count
            ctl = @data.getbyte(pos)
            pos += 1
            run = (ctl & 0x7F) + 1
            if ctl.anybits?(0x80)
              vals = @data[pos, run * 2].unpack("n*")
              pos += run * 2
            else
              vals = @data[pos, run].unpack("C*")
              pos += run
            end
            vals.each { |v| points << (last += v) }
          end
          [points, pos]
        end

        def read_deltas(pos, count)
          out = []
          while out.size < count
            ctl = @data.getbyte(pos)
            pos += 1
            run = (ctl & 0x3F) + 1
            if ctl.anybits?(0x80)
              out.concat(Array.new(run, 0))
            elsif ctl.anybits?(0x40)
              out.concat(@data[pos, run * 2].unpack("s>*"))
              pos += run * 2
            else
              out.concat(@data[pos, run].unpack("c*"))
              pos += run
            end
          end
          [out.first(count), pos]
        end
      end
    end
  end
end
