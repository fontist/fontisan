# frozen_string_literal: true

module Fontisan
  module Audit
    # Raw STAT table readers shared by the audit checks. Malformed data
    # reads as absent (empty arrays), matching the native model.
    module StatTable
      # One STAT design axis record.
      Axis = Struct.new(:tag, :name_id, :ordering)
      # One STAT axis value: +values+ is an array of raw Fixed values for
      # formats 1-3; +axis_values+ is an array of [axis_index, raw] pairs for
      # format 4.
      AxisValue = Struct.new(:format, :axis_index, :flags, :value_name_id,
                             :raw_values, :axis_values)

      module_function

      # Shortest decimal for a 16.16 Fixed value (font-types `Fixed` Display):
      # the fewest decimal places (at most 5) whose rounding is closer than half
      # a unit in the last place.
      def fixed_shortest(raw)
        sign = raw.negative? ? "-" : ""
        magnitude = raw.abs
        one = 1 << 16
        (0..5).each do |places|
          power = 10**places
          digits = ((2 * magnitude * power) + one) / (2 * one)
          next unless ((digits * one) - (magnitude * power)).abs * 2 < power

          return sign + decimal(digits, places)
        end
        sign + decimal(magnitude / one, 0)
      end

      def decimal(digits, places)
        return digits.to_s if places.zero?

        power = 10**places
        format("%d.%0#{places}d", digits / power, digits % power)
      end
      private_class_method :decimal

      def axes(data)
        return [] if data.nil? || data.bytesize < 12

        _major, _minor, axis_size, axis_count, axes_offset =
          data.byteslice(0, 12).unpack("nnnnN")
        return [] if axis_size.to_i.zero?

        Array.new(axis_count) do |i|
          off = axes_offset + (i * axis_size)
          bytes = data.byteslice(off, 8)
          break nil if bytes.nil? || bytes.bytesize < 8

          tag, name_id, ordering = bytes.unpack("a4nn")
          Axis.new(tag.to_s.force_encoding(Encoding::UTF_8), name_id, ordering)
        end.compact
      end

      def axis_values(data)
        return [] if data.nil? || data.bytesize < 18

        _major, _minor, _size, _axis_count, _axes_offset, count, values_at =
          data.byteslice(0, 18).unpack("nnnnNnN")
        return [] if count.to_i.zero?

        out = []
        count.times do |i|
          rel = data.byteslice(values_at + (i * 2), 2)&.unpack1("n")
          break unless rel

          value = parse_axis_value(data, values_at + rel)
          break unless value

          out << value
        end
        out
      end

      def parse_axis_value(data, rec)
        format = data.byteslice(rec, 2)&.unpack1("n")
        return nil unless format

        if format == 4
          axis_count, flags, value_name_id =
            data.byteslice(rec + 2, 6)&.unpack("nnn")
          return nil unless axis_count

          axis_values = Array.new(axis_count) do |j|
            bytes = data.byteslice(rec + 8 + (j * 6), 6)
            break nil if bytes.nil? || bytes.bytesize < 6

            bytes.unpack("nN").then { |index, raw| [index, raw] }
          end.compact
          return AxisValue.new(4, nil, flags, value_name_id, nil, axis_values)
        end

        axis_index, flags, value_name_id =
          data.byteslice(rec + 2, 6)&.unpack("nnn")
        return nil unless axis_index

        case format
        when 1
          raw = data.byteslice(rec + 8, 4)&.unpack1("N")
          return nil unless raw

          AxisValue.new(1, axis_index, flags, value_name_id, [raw], nil)
        when 2
          raws = data.byteslice(rec + 8, 12)&.unpack("N3")
          return nil unless raws

          AxisValue.new(2, axis_index, flags, value_name_id, raws, nil)
        when 3
          raws = data.byteslice(rec + 8, 8)&.unpack("N2")
          return nil unless raws

          AxisValue.new(3, axis_index, flags, value_name_id, raws, nil)
        end
      end
    end
  end
end
