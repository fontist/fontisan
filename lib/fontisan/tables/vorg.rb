# frozen_string_literal: true

module Fontisan
  module Tables
    # Parser for the 'VORG' (Vertical Origin) table
    #
    # The VORG table stores the vertical origin Y coordinate for glyphs that
    # do not use the value derived from the glyph's top side bearing and
    # outline bounds.
    #
    # Reference: OpenType specification, VORG table
    # https://learn.microsoft.com/en-us/typography/opentype/spec/vorg
    #
    # @example Reading a VORG table
    #   vorg = Fontisan::Tables::Vorg.read(data)
    #   vorg.vertical_origin_y(42) # => 880
    class Vorg < Binary::BaseRecord
      extend Registered

      register_tag "VORG"

      uint16 :major_version
      uint16 :minor_version
      int16 :default_vert_origin_y
      uint16 :num_vert_origin_y_metrics

      # Get version as a float
      #
      # @return [Float] Version number (typically 1.0)
      def version
        major_version + (minor_version / 10.0)
      end

      # The (glyph_index, vert_origin_y) records, in table order.
      #
      # @return [Array<Array(Integer, Integer)>] [[glyph_id, origin_y], ...]
      def metrics
        @metrics ||= begin
          data = raw_data.to_s.b
          out = []
          num_vert_origin_y_metrics.to_i.times do |i|
            slice = data.byteslice(8 + (i * 4), 4)
            break if slice.nil? || slice.bytesize < 4

            out << slice.unpack("ns>")
          end
          out
        end
      end

      # Height of +glyph_id+'s vertical origin above the baseline. A glyph
      # with an explicit record uses its value; every other glyph uses the
      # table's default.
      #
      # @param glyph_id [Integer]
      # @return [Integer]
      def vertical_origin_y(glyph_id)
        record = metrics.find { |gid, _| gid == glyph_id }
        record ? record[1] : default_vert_origin_y
      end
    end
  end
end
