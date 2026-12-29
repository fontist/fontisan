# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Reader and axis-pruning writer for the STAT table.
      #
      # Axis pruning removes design-axis records whose tag was dropped from
      # fvar, remaps the axis indexes in AxisValue tables, and drops
      # AxisValue records that only describe removed axes.
      class StatTable
        HEADER_SIZE_V1_0 = 18
        HEADER_SIZE_V1_1 = 20
        AXIS_VALUE_HEADER_SIZE = 8
        FORMAT_4_RECORD_SIZE = 6

        # Parsed design axis record.
        Axis = Struct.new(:tag, :raw)
        # Parsed AxisValue record.
        AxisValue = Struct.new(:format, :axis_index, :flags, :value_name_id,
                               :raw, :records)

        # @return [String] raw table bytes
        attr_reader :raw

        # @return [Integer]
        attr_reader :major_version, :minor_version, :design_axis_size,
                    :design_axis_count, :design_axes_offset,
                    :axis_value_count, :offset_to_axis_value_offsets,
                    :elided_fallback_name_id

        # @param raw [String] raw STAT bytes
        def initialize(raw)
          @raw = raw.to_s.b
          if @raw.bytesize < HEADER_SIZE_V1_0
            raise CorruptedVariationDataError.new(
              table: "STAT", details: "table shorter than header",
            )
          end

          @major_version, @minor_version, @design_axis_size,
            @design_axis_count, @design_axes_offset, @axis_value_count,
            @offset_to_axis_value_offsets =
            @raw.byteslice(0, HEADER_SIZE_V1_0).unpack("nnnnNnN")
          @header_size = @minor_version >= 1 ? HEADER_SIZE_V1_1 : HEADER_SIZE_V1_0
          if @header_size == HEADER_SIZE_V1_1 && @raw.bytesize >= HEADER_SIZE_V1_1
            @elided_fallback_name_id = @raw.byteslice(18, 2).unpack1("n")
          end
        end

        # @return [Array<Axis>]
        def design_axes
          @design_axes ||= Array.new(@design_axis_count) do |i|
            start = @design_axes_offset + (i * @design_axis_size)
            bytes = @raw.byteslice(start, @design_axis_size)
            if bytes.nil? || bytes.bytesize < @design_axis_size ||
                @design_axis_size < 4
              raise CorruptedVariationDataError.new(
                table: "STAT", details: "design axis record truncated",
              )
            end

            tag = bytes.byteslice(0, 4).dup.force_encoding(Encoding::UTF_8)
            Axis.new(tag, bytes)
          end
        end

        # @return [Array<String>] design axis tags
        def axis_tags
          design_axes.map(&:tag)
        end

        # @return [Array<Integer>] name IDs referenced by this STAT table
        def name_ids
          ids = []
          ids << @elided_fallback_name_id if @elided_fallback_name_id
          design_axes.each do |axis|
            ids << axis.raw.byteslice(4, 2).unpack1("n") if axis.raw.bytesize >= 6
          end
          axis_values.each do |value|
            ids << value.value_name_id if value.value_name_id
          end
          ids.uniq
        end

        # @return [Array<AxisValue>]
        def axis_values
          @axis_values ||= parse_axis_values
        end

        # Prune STAT design axes in +dropped_tags+.
        #
        # @param dropped_tags [Array<String>] fvar axis tags removed
        # @return [String] rebuilt STAT bytes (raw when no tag matches)
        def prune_axes(dropped_tags)
          dropped = Array(dropped_tags).map(&:to_s)
          return @raw if dropped.empty?

          kept_axes = []
          axis_map = {}
          design_axes.each_with_index do |axis, index|
            next if dropped.include?(axis.tag)

            axis_map[index] = kept_axes.length
            kept_axes << axis
          end
          return @raw if kept_axes.length == design_axes.length

          kept_values = axis_values.filter_map do |value|
            prune_value(value, axis_map)
          end
          rebuild(kept_axes, kept_values)
        end

        private

        def prune_value(value, axis_map)
          if value.format == 4
            kept_records = value.records.filter_map do |axis_index, raw_value|
              new_index = axis_map[axis_index]
              new_index.nil? ? nil : [new_index, raw_value]
            end
            return nil if kept_records.empty?

            bytes = +"".b
            bytes << [4, kept_records.length, value.flags, value.value_name_id].pack("nnnn")
            kept_records.each do |index, raw_value|
              bytes << [index].pack("n") << raw_value
            end
            bytes
          else
            new_index = axis_map[value.axis_index]
            return nil if new_index.nil?
            return value.raw if new_index == value.axis_index

            patched = value.raw.dup
            patched[2, 2] = [new_index].pack("n")
            patched
          end
        end

        def parse_axis_values
          return [] if @axis_value_count.zero? ||
            @offset_to_axis_value_offsets.zero?

          array_start = @offset_to_axis_value_offsets
          Array.new(@axis_value_count) do |i|
            rel = @raw.byteslice(array_start + (i * 2), 2).to_s.unpack1("n")
            start = array_start + rel
            parse_axis_value(start)
          end
        end

        def parse_axis_value(start)
          if start + AXIS_VALUE_HEADER_SIZE > @raw.bytesize
            raise CorruptedVariationDataError.new(
              table: "STAT", details: "axis value truncated",
            )
          end

          format, second, flags, name_id = @raw.byteslice(start, 8).unpack("n4")
          if format == 4
            axis_count = second
            records = Array.new(axis_count) do |i|
              offset = start + AXIS_VALUE_HEADER_SIZE + (i * FORMAT_4_RECORD_SIZE)
              bytes = @raw.byteslice(offset, FORMAT_4_RECORD_SIZE)
              if bytes.nil? || bytes.bytesize < FORMAT_4_RECORD_SIZE
                raise CorruptedVariationDataError.new(
                  table: "STAT", details: "format 4 axis value truncated",
                )
              end

              [bytes.byteslice(0, 2).unpack1("n"), bytes.byteslice(2, 4)]
            end
            raw = @raw.byteslice(start, AXIS_VALUE_HEADER_SIZE +
              (axis_count * FORMAT_4_RECORD_SIZE))
            AxisValue.new(4, nil, flags, name_id, raw, records)
          else
            length = axis_value_length(format)
            if length.nil?
              raise CorruptedVariationDataError.new(
                table: "STAT", details: "unsupported AxisValue format #{format}",
              )
            end

            bytes = @raw.byteslice(start, length)
            if bytes.nil? || bytes.bytesize < length
              raise CorruptedVariationDataError.new(
                table: "STAT", details: "axis value truncated",
              )
            end

            AxisValue.new(format, second, flags, name_id, bytes, nil)
          end
        end

        def axis_value_length(format)
          case format
          when 1 then 12
          when 2 then 20
          when 3 then 16
          end
        end

        def rebuild(kept_axes, kept_values)
          header = +"".b
          new_axes_offset = @header_size
          axes_bytes = kept_axes.map(&:raw).join
          array_start = new_axes_offset + axes_bytes.bytesize
          values_bytes = +"".b
          offset_array = +"".b
          if kept_values.empty?
            values_offset = 0
          else
            values_offset = array_start
            base = kept_values.length * 2
            kept_values.each_with_index do |value, _index|
              rel = base + values_bytes.bytesize
              if rel > 0xFFFF
                raise SubsettingError,
                      "STAT axis value offset exceeds Offset16 range"
              end

              offset_array << [rel].pack("n")
              values_bytes << value
            end
          end

          header << [@major_version, @minor_version, @design_axis_size,
                     kept_axes.length, new_axes_offset, kept_values.length,
                     values_offset].pack("nnnnNnN")
          header << [@elided_fallback_name_id || 0].pack("n") if @header_size == HEADER_SIZE_V1_1
          header + axes_bytes + offset_array + values_bytes
        end
      end
    end
  end
end
