# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Parsed TupleVariationHeader shared by gvar glyph data and cvar.
      #
      # The header carries an optional embedded peak tuple, an optional
      # intermediate start/end region and a shared tuple index when the
      # peak is not embedded.
      class TupleVariationHeader
        EMBEDDED_PEAK_TUPLE = 0x8000
        INTERMEDIATE_REGION = 0x4000
        PRIVATE_POINT_NUMBERS = 0x2000
        TUPLE_INDEX_MASK = 0x0FFF
        FIXED_SIZE = 4

        # @return [Integer] size of the serialized tuple data in bytes
        attr_reader :variation_data_size

        # @return [Integer] raw tupleIndex field (flags + shared index)
        attr_reader :flags

        # @return [Array<Integer>, nil] embedded peak tuple raw F2DOT14 values
        attr_reader :peak

        # @return [Array<Integer>, nil] intermediate region start tuple
        attr_reader :start

        # @return [Array<Integer>, nil] intermediate region end tuple
        attr_reader :finish

        # @return [String] serialized tuple data (point numbers + deltas)
        attr_accessor :data

        # Parse one tuple header at +pos+ within +data+.
        #
        # @param data [String] binary glyph variation data (or cvar headers)
        # @param pos [Integer] byte offset of the header
        # @param axis_count [Integer] source axis count
        # @return [Array(TupleVariationHeader, Integer)] header and next offset
        def self.read(data, pos, axis_count)
          if pos + FIXED_SIZE > data.bytesize
            raise CorruptedVariationDataError.new(
              table: "TupleVariationHeader",
              details: "header truncated at offset #{pos}",
            )
          end

          size, flags = data.byteslice(pos, FIXED_SIZE).unpack("nn")
          pos += FIXED_SIZE

          peak = nil
          if (flags & EMBEDDED_PEAK_TUPLE) != 0
            peak, pos = read_vector(data, pos, axis_count)
          end

          start = nil
          finish = nil
          if (flags & INTERMEDIATE_REGION) != 0
            start, pos = read_vector(data, pos, axis_count)
            finish, pos = read_vector(data, pos, axis_count)
          end

          header = new(size, flags, peak, start, finish)
          [header, pos]
        end

        # Read +axis_count+ signed 16-bit F2DOT14 integers.
        #
        # @param data [String]
        # @param pos [Integer]
        # @param axis_count [Integer]
        # @return [Array(Array<Integer>, Integer)]
        def self.read_vector(data, pos, axis_count)
          bytes = axis_count * 2
          if pos + bytes > data.bytesize
            raise CorruptedVariationDataError.new(
              table: "TupleVariationHeader",
              details: "tuple vector truncated at offset #{pos}",
            )
          end

          [data.byteslice(pos, bytes).unpack("s>*"), pos + bytes]
        end

        # Read a packed point-number block starting at +pos+.
        #
        # Returns the raw bytes of the block (including the count field)
        # and the position after it. A count of zero means "all points"
        # and has no run bytes.
        #
        # @param data [String]
        # @param pos [Integer]
        # @return [Array(String, Integer)]
        def self.read_packed_points(data, pos)
          if pos >= data.bytesize
            raise CorruptedVariationDataError.new(
              table: "TupleVariationHeader",
              details: "point numbers truncated",
            )
          end

          start = pos
          first = data.getbyte(pos)
          pos += 1
          count = first & 0x7F
          if (first & 0x80) != 0
            second = data.getbyte(pos)
            if second.nil?
              raise CorruptedVariationDataError.new(
                table: "TupleVariationHeader",
                details: "point number count truncated",
              )
            end

            pos += 1
            count = (count << 8) | second
          end

          remaining = count
          while remaining.positive?
            control = data.getbyte(pos)
            if control.nil?
              raise CorruptedVariationDataError.new(
                table: "TupleVariationHeader",
                details: "point number runs truncated",
              )
            end

            pos += 1
            run = (control & 0x7F) + 1
            pos += (control & 0x80).zero? ? run : run * 2
            if pos > data.bytesize
              raise CorruptedVariationDataError.new(
                table: "TupleVariationHeader",
                details: "point number run past data",
              )
            end

            remaining -= run
          end

          [data.byteslice(start, pos - start), pos]
        end

        # @param size [Integer]
        # @param flags [Integer]
        # @param peak [Array<Integer>, nil]
        # @param start [Array<Integer>, nil]
        # @param finish [Array<Integer>, nil]
        def initialize(size, flags, peak, start, finish)
          @variation_data_size = size
          @flags = flags
          @peak = peak
          @start = start
          @finish = finish
          @data = nil
        end

        # @return [Boolean]
        def embedded_peak?
          (@flags & EMBEDDED_PEAK_TUPLE) != 0
        end

        # @return [Boolean]
        def intermediate?
          (@flags & INTERMEDIATE_REGION) != 0
        end

        # @return [Boolean]
        def private_points?
          (@flags & PRIVATE_POINT_NUMBERS) != 0
        end

        # @return [Integer] shared tuple index (low 12 bits)
        def shared_index
          @flags & TUPLE_INDEX_MASK
        end

        # Resolve the full source-order peak vector.
        #
        # @param shared_tuples [Array<Array<Integer>>] parsed shared tuples
        # @return [Array<Integer>, nil]
        def peak_vector(shared_tuples)
          return @peak if embedded_peak?

          shared_tuples[shared_index]
        end

        # Return a copy projected onto +axis_selection+.
        #
        # Returns nil when the tuple is inactive in the retained design
        # space (its peak varies along a removed axis, or it references a
        # shared tuple that was dropped).
        #
        # @param axis_selection [AxisSelection]
        # @param shared_remap [Array<Integer, nil>] old shared index -> new
        # @param shared_tuples [Array<Array<Integer>>] source shared tuples
        # @return [TupleVariationHeader, nil]
        def project(axis_selection, shared_remap, shared_tuples)
          return self if axis_selection.identity?

          if embedded_peak?
            new_peak = axis_selection.project_peak(@peak)
            return nil if new_peak.nil?

            new_flags = @flags
          else
            old_index = shared_index
            new_index = shared_remap[old_index]
            return nil if new_index.nil?

            source_peak = shared_tuples[old_index]
            return nil if source_peak.nil?
            return nil if axis_selection.project_peak(source_peak).nil?

            new_peak = nil
            new_flags = (@flags & ~TUPLE_INDEX_MASK) | new_index
          end

          new_start = nil
          new_finish = nil
          if intermediate?
            new_start = axis_selection.project_vector(@start) if @start
            new_finish = axis_selection.project_vector(@finish) if @finish
          end

          header = TupleVariationHeader.new(
            @variation_data_size, new_flags, new_peak, new_start, new_finish
          )
          header.data = @data
          header
        end

        # Serialize the header fields (without tuple data).
        #
        # @return [String] binary header bytes
        def to_binary
          io = +"".b
          io << [@variation_data_size, @flags].pack("nn")
          io << @peak.pack("s>*") if embedded_peak? && @peak
          if intermediate?
            io << @start.pack("s>*") if @start
            io << @finish.pack("s>*") if @finish
          end
          io
        end
      end
    end
  end
end
