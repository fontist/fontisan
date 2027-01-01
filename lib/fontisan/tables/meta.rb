# frozen_string_literal: true

module Fontisan
  module Tables
    # Parser for the 'meta' (Metadata) table
    #
    # The meta table stores tagged metadata blocks. The `dlng` (design
    # languages) and `slng` (supported languages) blocks hold comma-separated
    # script/language tags and are how a CJK font declares its menu group.
    #
    # Reference: OpenType specification, meta table
    # https://learn.microsoft.com/en-us/typography/opentype/spec/meta
    #
    # @example Reading the design languages
    #   meta = Fontisan::Tables::Meta.read(data)
    #   meta.script_lang_tags("dlng") # => ["Jpan"]
    class Meta < Binary::BaseRecord
      extend Registered

      register_tag "meta"

      uint32 :version
      uint32 :flags
      uint32 :reserved
      uint32 :data_maps_count

      # One data map record: tag, offset from the table start, length in bytes.
      DataMap = Struct.new(:tag, :data_offset, :data_length)

      # The data maps, in table order.
      #
      # @return [Array<DataMap>]
      def data_maps
        @data_maps ||= begin
          data = raw_data.to_s.b
          out = []
          data_maps_count.to_i.times do |i|
            record = data.byteslice(16 + (i * 12), 12)
            break if record.nil? || record.bytesize < 12

            tag = record.byteslice(0, 4).force_encoding("UTF-8")
            offset, length = record.byteslice(4, 8).unpack("NN")
            out << DataMap.new(tag, offset, length)
          end
          out
        end
      end

      # The raw data bytes of +tag+, or nil when the table has no such map or
      # the range runs past the table.
      #
      # @param tag [String] e.g. "dlng", "slng"
      # @return [String, nil]
      def data_for(tag)
        map = data_maps.find { |entry| entry.tag == tag }
        return nil unless map

        data = raw_data.to_s.b
        return nil if map.data_offset + map.data_length > data.bytesize

        data.byteslice(map.data_offset, map.data_length)
      end

      # The script/language tags of +tag+ (`dlng`/`slng`): the block is a
      # comma-separated list, tags trimmed of spaces and commas.
      #
      # @param tag [String]
      # @return [Array<String>]
      def script_lang_tags(tag)
        bytes = data_for(tag)
        return [] unless bytes

        text = bytes.dup.force_encoding("UTF-8")
        return [] unless text.valid_encoding?

        text.split(",").map { |item| item.gsub(/\A[ ,]+|[ ,]+\z/, "") }.reject(&:empty?)
      end
    end
  end
end
