# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Every fvar axis must have a DesignAxisRecord in the STAT table.
      #
      # Port of Fontspector's `opentype/varfont/STAT_axis_record_for_each_axis`
      # check.
      class OpentypeVarfontStatAxisRecordForEachAxisCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          stat_tags = design_axis_tags(font)
          return [] unless stat_tags

          fvar_tags = fvar.axes.map(&:axis_tag)
          missing = fvar_tags.reject { |tag| stat_tags.include?(tag) }
          return [] if missing.empty?

          bullets = missing.map { |tag| "* #{tag}" }.join("\n")
          [issue(severity: :error,
                 message: "STAT table is missing Axis Records for the " \
                          "following axes:\n\n#{bullets}",
                 location: "STAT.designAxes")]
        end

        def self.design_axis_tags(font)
          data = font.table_data("STAT")
          return nil if data.nil? || data.bytesize < 14

          _major, _minor, axis_size, axis_count, axes_offset =
            data.byteslice(0, 12).unpack("nnnnN")
          return nil if axis_size.nil? || axis_count.nil? || axes_offset.nil?

          tags = []
          axis_count.times do |i|
            off = axes_offset + (i * axis_size)
            break if off + 4 > data.bytesize

            tags << data.byteslice(off, 4)
          end
          tags
        end
        private_class_method :design_axis_tags

        def self.code
          :"opentype/varfont/STAT_axis_record_for_each_axis"
        end
      end
    end
  end
end
