# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Informational summary of the STAT design axis ordering.
      #
      # Port of Fontspector's `googlefonts/STAT/axis_order` check (a collection
      # check in Fontspector; the per-font audit is a collection of one).
      class GooglefontsStatAxisOrderCheck < Check
        def self.call(font)
          data = font.has_table?("STAT") ? font.table_data("STAT") : nil
          axes = data ? StatTable.axes(data) : []
          if axes.empty?
            return [issue(
              severity: :info,
              message: "All of the fonts lack a STAT table.",
              location: "STAT",
            )]
          end
          ordered = axes.each_with_index
            .sort_by { |axis, index| [axis.ordering, index] }
            .map(&:first)
          key = ordered.map { |axis| display_tag(axis.tag) }.join("-")
          message = "None of the fonts lack a STAT table.\n\n\tAnd these are the " \
                    "most common STAT axis orderings:\n\t#{key}: 1"
          [issue(severity: :info, message: message, location: "STAT")]
        end

        # Tag Display: printable ASCII as-is, other bytes `{0xNN}`.
        def self.display_tag(tag)
          tag.to_s.b.bytes.map do |byte|
            if byte >= 0x20 && byte <= 0x7E
              byte.chr
            else
              format("{0x%02X}", byte)
            end
          end.join
        end
        private_class_method :display_tag

        def self.code
          :"googlefonts/STAT/axis_order"
        end
      end
    end
  end
end
