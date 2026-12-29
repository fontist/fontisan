# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The glyf table length must equal the final loca offset.
      #
      # Port of Fontspector's `opentype/glyf_unused_data` check.
      class OpentypeGlyfUnusedDataCheck < Check
        def self.call(font)
          glyf = font.table_data("glyf")
          return [] unless glyf

          unless font.has_table?("loca")
            raise "No loca table"
          end

          head = font.table("head")
          data = font.table_data("loca") || "".b
          long_format = head.index_to_loc_format.to_i != 0
          entry_size = long_format ? 4 : 2
          entries = data.bytesize / entry_size
          last_index = raw_offset(data, entries - 1, long_format)
          raise "Invalid loca table" if last_index.nil?

          if glyf.bytesize > last_index
            [issue(severity: :error,
                   message: "Unused data at the end of the glyf table",
                   location: "glyf")]
          elsif glyf.bytesize < last_index
            [issue(severity: :error,
                   message: "Missing data at the end of the glyf table",
                   location: "glyf")]
          else
            []
          end
        end

        def self.raw_offset(data, index, long_format)
          return nil if index.negative?

          if long_format
            bytes = data.byteslice(index * 4, 4)
            bytes && bytes.bytesize == 4 ? bytes.unpack1("N") : nil
          else
            bytes = data.byteslice(index * 2, 2)
            bytes && bytes.bytesize == 2 ? bytes.unpack1("n") * 2 : nil
          end
        end
        private_class_method :raw_offset

        def self.code
          :"opentype/glyf_unused_data"
        end
      end
    end
  end
end
