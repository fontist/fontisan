# frozen_string_literal: true

module Fontisan
  module Tables
    # BinData structure for the 'vhea' (Vertical Header) table
    #
    # The vhea table contains vertical layout metrics for the entire font:
    # vertical ascent/descent, line gap, and the number of vertical metrics
    # in the vmtx table.
    #
    # Reference: OpenType specification, vhea table
    # https://learn.microsoft.com/en-us/typography/opentype/spec/vhea
    #
    # @example Reading a vhea table
    #   vhea = Fontisan::Tables::Vhea.read(data)
    #   vhea.number_of_long_ver_metrics # => 258
    class Vhea < Binary::BaseRecord
      extend Registered

      register_tag "vhea"
      # Table size in bytes (fixed size)
      TABLE_SIZE = 36

      # Version 1.0 (0x00010000) and 1.1 (0x00011000)
      VERSION_1_0 = 0x00010000
      VERSION_1_1 = 0x00011000

      # Version as 16.16 fixed-point (stored as int32)
      int32 :version_raw

      # Vertical typographic ascender
      int16 :ascent

      # Vertical typographic descender
      int16 :descent

      # Vertical typographic line gap
      int16 :line_gap

      # Maximum advance height value in vmtx table
      int16 :advance_height_max

      # Minimum top sidebearing value in vmtx table
      int16 :min_top_side_bearing

      # Minimum bottom sidebearing value in vmtx table
      int16 :min_bottom_side_bearing

      # Maximum extent: max(tsb + (yMax - yMin))
      int16 :y_max_extent

      # Used to calculate the slope of the cursor (rise/run)
      int16 :caret_slope_rise

      # Used to calculate the slope of the cursor (rise/run)
      int16 :caret_slope_run

      # Amount by which slanted highlight should be shifted
      int16 :caret_offset

      # Reserved fields (must be zero)
      skip length: 8

      # Format of metric data (0 for current format)
      int16 :metric_data_format

      # Number of vMetric entries in vmtx table
      uint16 :number_of_long_ver_metrics

      # Convert version from fixed-point to float
      #
      # @return [Float] Version number (typically 1.0)
      def version
        fixed_to_float(version_raw)
      end

      # Check if the table is valid
      #
      # @return [Boolean] True if valid, false otherwise
      def valid?
        [VERSION_1_0, VERSION_1_1].include?(version_raw) &&
          metric_data_format.zero? &&
          number_of_long_ver_metrics.to_i >= 1
      end

      # Validation helper: Check if version is valid
      def valid_version?
        [VERSION_1_0, VERSION_1_1].include?(version_raw)
      end

      # Validation helper: Check if metric data format is valid
      def valid_metric_data_format?
        metric_data_format.zero?
      end

      # Validation helper: Check if number of v metrics is valid
      def valid_number_of_long_ver_metrics?
        number_of_long_ver_metrics.to_i >= 1
      end
    end
  end
end
