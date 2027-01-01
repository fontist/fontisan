# frozen_string_literal: true

module Fontisan
  module Tables
    # Parser for the 'vmtx' (Vertical Metrics) table
    #
    # The vmtx table contains vertical metrics for each glyph in the font:
    # advance height and top side bearing, mirroring hmtx for vertical text.
    #
    # Structure:
    # - vMetrics[numberOfLongVerMetrics]: Array of LongVerMetric records
    #   (advanceHeight uint16, tsb int16)
    # - topSideBearings[numGlyphs - numberOfLongVerMetrics]: Array of int16
    #
    # The table is context-dependent and requires:
    # - numberOfLongVerMetrics from vhea table
    # - numGlyphs from maxp table
    #
    # Reference: OpenType specification, vmtx table
    # https://learn.microsoft.com/en-us/typography/opentype/spec/vmtx
    #
    # @example Parsing vmtx with context
    #   vhea = font.table("vhea")
    #   maxp = font.table("maxp")
    #   vmtx = Fontisan::Tables::Vmtx.read(data)
    #   vmtx.parse_with_context(vhea.number_of_long_ver_metrics, maxp.num_glyphs)
    #   vmtx.metric_for(42) # => { advance_height: 1000, top_side_bearing: 88 }
    class Vmtx < Binary::BaseRecord
      extend Registered

      register_tag "vmtx"

      # LongVerMetric record structure
      class LongVerMetric < Binary::BaseRecord
        uint16 :advance_height
        int16 :top_side_bearing
      end

      # Store the raw data for deferred parsing
      attr_accessor :raw_data

      # Parsed vertical metrics array
      # @return [Array<Hash>] Array of metrics hashes
      attr_reader :v_metrics

      # Parsed top side bearings array
      # @return [Array<Integer>] Array of TSB values
      attr_reader :top_side_bearings

      # Number of vertical metrics from vhea table
      # @return [Integer] Number of LongVerMetric records
      attr_reader :number_of_long_ver_metrics

      # Total number of glyphs from maxp table
      # @return [Integer] Total glyph count
      attr_reader :num_glyphs

      # Override read to capture raw data
      #
      # @param io [IO, String] Input data
      # @return [Vmtx] Parsed table instance
      def self.read(io)
        instance = new
        instance.raw_data = if io.nil?
                              "".b
                            elsif io.is_a?(String)
                              io
                            else
                              io.read || "".b
                            end
        instance
      end

      # Parse the table with font context
      #
      # @param number_of_long_ver_metrics [Integer] From vhea
      # @param num_glyphs [Integer] From maxp
      # @raise [ArgumentError] If context parameters are invalid
      def parse_with_context(number_of_long_ver_metrics, num_glyphs)
        @number_of_long_ver_metrics = number_of_long_ver_metrics
        @num_glyphs = num_glyphs
        count = [number_of_long_ver_metrics.to_i, num_glyphs.to_i].max
        bytes = raw_data.to_s.b

        @v_metrics = []
        count.times do |i|
          slice = bytes.byteslice(i * 4, 4)
          break if slice.nil? || slice.bytesize < 4

          advance, bearing = slice.unpack("ns>")
          @v_metrics << { advance_height: advance, top_side_bearing: bearing }
        end

        short_count = num_glyphs.to_i - @v_metrics.length
        offset = @v_metrics.length * 4
        @top_side_bearings = []
        if short_count.positive?
          short_count.times do |i|
            slice = bytes.byteslice(offset + (i * 2), 2)
            break if slice.nil? || slice.bytesize < 2

            @top_side_bearings << slice.unpack1("s>")
          end
        end
        self
      end

      # Get vertical metrics for a glyph ID, as the vmtx metrics tables read
      # them: glyphs past the long metrics share the last advance and take their
      # top side bearing from the trailing array.
      #
      # @param glyph_id [Integer]
      # @return [Hash, nil] { advance_height:, top_side_bearing: } or nil when
      #   the table has no data for the glyph
      def metric_for(glyph_id)
        raise "Table not parsed. Call parse_with_context first." unless @v_metrics

        return nil if glyph_id.negative?

        if glyph_id < @v_metrics.length
          @v_metrics[glyph_id]
        else
          last = @v_metrics.last
          return nil unless last

          tsb = @top_side_bearings[glyph_id - @v_metrics.length]
          { advance_height: last[:advance_height], top_side_bearing: tsb }
        end
      end

      # Advance height for +glyph_id+ (the last long advance past the array).
      #
      # @param glyph_id [Integer]
      # @return [Integer, nil]
      def advance(glyph_id)
        return nil unless @v_metrics && !@v_metrics.empty?

        metric = @v_metrics[glyph_id]
        return metric[:advance_height] if metric

        @v_metrics.last[:advance_height]
      end

      # Top side bearing for +glyph_id+, nil when out of table data.
      #
      # @param glyph_id [Integer]
      # @return [Integer, nil]
      def top_side_bearing(glyph_id)
        metric_for(glyph_id)&.fetch(:top_side_bearing, nil)
      end

      # Check if the table has been parsed with context
      #
      # @return [Boolean] True if parsed, false otherwise
      def parsed?
        !@v_metrics.nil?
      end
    end
  end
end
