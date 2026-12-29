# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Reader and axis-pruning writer for the fvar table.
      #
      # fvar layout (OpenType 1.8):
      #   uint16 majorVersion, minorVersion
      #   uint16 axesArrayOffset
      #   uint16 reserved
      #   uint16 axisCount, axisSize
      #   uint16 instanceCount, instanceSize
      #   VariationAxisRecord axes[axisCount]
      #   InstanceRecord instances[instanceCount]
      class FvarTable
        HEADER_SIZE = 16
        AXIS_TAG_SIZE = 4
        INSTANCE_HEADER_SIZE = 4
        COORDINATE_SIZE = 4

        # @return [String] raw fvar table bytes
        attr_reader :raw

        # @return [Integer]
        attr_reader :major_version, :minor_version, :axes_array_offset,
                    :reserved, :axis_count, :axis_size, :instance_count,
                    :instance_size

        # @param raw [String] raw fvar bytes
        def initialize(raw)
          @raw = raw.to_s.b
          if @raw.bytesize < HEADER_SIZE
            raise CorruptedVariationDataError.new(
              table: "fvar", details: "table shorter than header",
            )
          end

          @major_version, @minor_version, @axes_array_offset, @reserved,
            @axis_count, @axis_size, @instance_count, @instance_size =
            @raw.byteslice(0, HEADER_SIZE).unpack("n8")
        end

        # @return [Array<String>] axis tags in source order
        def axis_tags
          @axis_tags ||= Array.new(@axis_count) do |i|
            offset = @axes_array_offset + (i * @axis_size)
            @raw.byteslice(offset, AXIS_TAG_SIZE).to_s.dup.force_encoding(Encoding::UTF_8)
          end
        end

        # @return [Array<Integer>] name IDs of the axis name records
        def axis_name_ids
          return [] if @axis_size < 20

          Array.new(@axis_count) do |i|
            offset = @axes_array_offset + (i * @axis_size) + 18
            @raw.byteslice(offset, 2).to_s.unpack1("n")
          end.compact
        end

        # @return [Array<Integer>] name IDs referenced by instance records
        #   (subfamily name and optional postScriptNameID)
        def instance_name_ids
          axes_end = @axes_array_offset + (@axis_count * @axis_size)
          coords_bytes = INSTANCE_HEADER_SIZE + (@axis_count * COORDINATE_SIZE)
          ids = []
          @instance_count.times do |i|
            record = @raw.byteslice(axes_end + (i * @instance_size), @instance_size)
            next if record.nil? || record.bytesize < INSTANCE_HEADER_SIZE

            ids << record.byteslice(0, 2).unpack1("n")
            next unless @instance_size >= coords_bytes + 2

            ids << record.byteslice(coords_bytes, 2).unpack1("n")
          end
          ids.uniq
        end

        # Retain only the axes at +keep_indices+, in source order.
        #
        # Named instances keep their records with coordinates for the
        # retained axes only; postScriptNameID and any trailing bytes are
        # preserved.
        #
        # @param keep_indices [Array<Integer>] source axis indices to keep
        # @return [String] raw subset fvar bytes
        def subset_axes(keep_indices)
          keep = keep_indices.uniq.sort
          return @raw if keep == (0...@axis_count).to_a
          if keep.empty?
            raise SubsettingError, "Cannot subset fvar to zero axes"
          end

          axes_end = @axes_array_offset + (@axis_count * @axis_size)
          axes_bytes = keep.map do |i|
            @raw.byteslice(@axes_array_offset + (i * @axis_size), @axis_size)
          end.join

          new_instance_size = @instance_size - ((@axis_count - keep.length) * COORDINATE_SIZE)
          instances_end = axes_end + (@instance_count * @instance_size)
          if instances_end > @raw.bytesize
            raise CorruptedVariationDataError.new(
              table: "fvar", details: "instance records run past the table",
            )
          end

          instances_bytes = build_instances(axes_end, keep, new_instance_size)
          header = [
            @major_version, @minor_version, HEADER_SIZE, @reserved,
            keep.length, @axis_size, @instance_count, new_instance_size
          ].pack("n8")

          header + axes_bytes + instances_bytes
        end

        # @return [Array<Array<Integer>>] instance coordinate raw values
        #   (int32 fixed) in source axis order
        def instance_coordinates
          axes_end = @axes_array_offset + (@axis_count * @axis_size)
          Array.new(@instance_count) do |i|
            record = @raw.byteslice(axes_end + (i * @instance_size), @instance_size)
            next [] if record.nil? || record.bytesize < INSTANCE_HEADER_SIZE

            record.byteslice(INSTANCE_HEADER_SIZE, @axis_count * COORDINATE_SIZE)
              .to_s.unpack("l>*")
          end
        end

        private

        def build_instances(start, keep, new_instance_size)
          tail_start = INSTANCE_HEADER_SIZE + (@axis_count * COORDINATE_SIZE)
          Array.new(@instance_count) do |i|
            record = @raw.byteslice(start + (i * @instance_size), @instance_size).to_s
            head = record.byteslice(0, INSTANCE_HEADER_SIZE).to_s
            tails = record.byteslice(tail_start..).to_s
            coords = keep.map do |axis_index|
              record.byteslice(INSTANCE_HEADER_SIZE + (axis_index * COORDINATE_SIZE), COORDINATE_SIZE).to_s
            end.join
            out = head + coords + tails
            out = out.ljust(new_instance_size, "\0".b) if out.bytesize < new_instance_size
            out
          end.join
        end
      end
    end
  end
end
