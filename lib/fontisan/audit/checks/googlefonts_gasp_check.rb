# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The gasp table must be set to optimize rendering on all sizes.
      #
      # Port of Fontspector's `googlefonts/gasp` check.
      class GooglefontsGaspCheck < Check
        NON_HINTING_MESSAGE = "If you are dealing with an unhinted font, it can " \
                              "be fixed by running the fonts through the command " \
                              "'gftools fix-nonhinting'\nGFTools is available at " \
                              "https://pypi.org/project/gftools/"

        def self.call(font)
          return [] if font.has_table?("CFF ") || font.has_table?("CFF2")

          unless font.has_table?("gasp")
            return [issue(
              severity: :error,
              message: "Font is missing the 'gasp' table. Try exporting the " \
                       "font with autohinting enabled.\n#{NON_HINTING_MESSAGE}",
              location: "gasp",
            )]
          end

          ranges = parse_ranges(font)
          if ranges.empty?
            return [issue(
              severity: :error,
              message: "The 'gasp' table has no values.\n#{NON_HINTING_MESSAGE}",
              location: "gasp",
            )]
          end
          unless ranges.any? { |max, _| max == 0xFFFF }
            return [issue(
              severity: :warning,
              message: "The 'gasp' table does not have an entry that applies " \
                       "for all font sizes. The gaspRange value for such entry " \
                       "should be set to 0xFFFF.",
              location: "gasp",
            )]
          end

          issues = [issue(
            severity: :info,
            message: "These are the ppm ranges declared on the gasp table:\n\n" \
                     "#{ranges_table(ranges)}\n",
            location: "gasp",
          )]
          ranges.each do |max, behavior|
            if max != 0xFFFF
              issues << issue(
                severity: :warning,
                message: "The gasp table has a range of #{max} that may be unnecessary",
                location: "gasp",
              )
            elsif behavior != 0x0F
              issues << issue(
                severity: :warning,
                message: "The gasp range 0xFFFF value 0x#{format('%02X', behavior)} " \
                         "should be set to 0x0F",
                location: "gasp",
              )
            end
          end
          issues
        end

        def self.parse_ranges(font)
          data = font.table_data("gasp")
          return [] unless data && data.bytesize >= 4

          _version, count = data.byteslice(0, 4).unpack("nn")
          out = []
          count.times do |i|
            off = 4 + (i * 4)
            break if off + 4 > data.bytesize

            out << data.byteslice(off, 4).unpack("nn")
          end
          out
        end
        private_class_method :parse_ranges

        def self.gasp_meaning(bits)
          meaning = []
          meaning << "- Use grid-fitting" if (bits & 0x0001) != 0
          meaning << "- Use grayscale rendering" if (bits & 0x0002) != 0
          if (bits & 0x0004) != 0
            meaning << "- Use gridfitting with ClearType symmetric smoothing"
          end
          if (bits & 0x0008) != 0
            meaning << "- Use smoothing along multiple axes with ClearType®"
          end
          meaning.join("\n\t")
        end
        private_class_method :gasp_meaning

        def self.ranges_table(ranges)
          rows = ranges.map { |max, bits| ["PPM <= #{max}", gasp_meaning(bits)] }
          widths = rows.transpose.map do |column|
            column.map { |cell| cell.split("\n").map(&:length).max }.max
          end
          lines = []
          rows.each_with_index do |row, row_index|
            cells = row.map { |cell| cell.split("\n", -1) }
            cells.map(&:length).max.times do |line_index|
              line = "|"
              cells.each_with_index do |cell_lines, col|
                text = cell_lines[line_index] || ""
                line += " #{text.ljust(widths[col])} |"
              end
              lines << line
            end
            next unless row_index.zero?

            lines << "|#{widths.map { |w| '-' * (w + 2) }.join('|')}|"
          end
          lines.join("\n")
        end
        private_class_method :ranges_table

        def self.code
          :"googlefonts/gasp"
        end
      end
    end
  end
end
