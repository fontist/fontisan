# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Static fonts must not carry multiple STAT axis values for one axis.
      #
      # Port of Fontspector's `STAT_in_statics` check.
      class StatInStaticsCheck < Check
        def self.call(font)
          return [] unless font.has_table?("STAT")
          return [] if font.has_table?("fvar")

          data = font.table_data("STAT")
          return [] unless data

          axes = design_axes(data)
          counts = Hash.new(0)
          axis_indices(data).each do |index|
            tag = axes[index]
            raise "Bad axis index in avis value record" unless tag

            counts[tag] += 1
          end
          counts.select { |_, count| count > 1 }.sort_by { |tag, _| tag }.map do |axis, count|
            issue(severity: :error,
                  message: "The STAT table has more than a single entry for " \
                           "the '#{axis}' axis (#{count}) on this static font " \
                           "which will causes problems on Windows.",
                  location: "STAT.axisValues")
          end
        end

        def self.design_axes(data)
          return [] if data.bytesize < 12

          _major, _minor, axis_size, axis_count, axes_offset =
            data.byteslice(0, 12).unpack("nnnnN")
          return [] if axis_size.to_i.zero?

          Array.new(axis_count) do |i|
            off = axes_offset + (i * axis_size)
            data.byteslice(off, 4) if off + 4 <= data.bytesize
          end
        end
        private_class_method :design_axes

        def self.axis_indices(data)
          return [] if data.bytesize < 18

          _major, _minor, _size, _axis_count, _axes_offset, count, values_at =
            data.byteslice(0, 18).unpack("nnnnNnN")
          return [] if count.to_i.zero?

          out = []
          count.times do |i|
            rel = data.byteslice(values_at + (i * 2), 2)&.unpack1("n")
            break unless rel

            rec = values_at + rel
            format = data.byteslice(rec, 2)&.unpack1("n")
            break unless format

            if format == 4
              axis_count = data.byteslice(rec + 6, 2)&.unpack1("n")
              break unless axis_count

              axis_count.times do |j|
                index = data.byteslice(rec + 8 + (j * 6), 2)&.unpack1("n")
                break unless index

                out << index
              end
            else
              index = data.byteslice(rec + 2, 2)&.unpack1("n")
              break unless index

              out << index
            end
          end
          out
        end
        private_class_method :axis_indices

        def self.code
          :STAT_in_statics
        end
      end
    end
  end
end
