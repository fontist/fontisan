# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Describes which design-space axes of a variable font are retained.
      #
      # Axis coordinates are stored as F2DOT14 integers in the binary
      # tables. Working in the raw integer domain avoids float rounding
      # errors when vectors are projected onto the retained axis subset.
      class AxisSelection
        # @return [Array<String>] all axis tags in the source font's order
        attr_reader :axis_tags

        # @return [Integer] number of axes in the source font
        attr_reader :old_axis_count

        # @return [Array<Integer>] source axis indices in new-axis order
        attr_reader :keep_indices

        # Build a selection that retains every axis.
        #
        # @param axis_tags [Array<String>] source axis tags in fvar order
        # @return [AxisSelection]
        def self.identity(axis_tags)
          new(axis_tags, (0...axis_tags.length).to_a)
        end

        # Build a selection from raw fvar table bytes and axis tags to keep.
        #
        # Kept axes keep the source order (matching fontTools/hb-subset).
        # Unknown tags in +keep_tags+ are ignored.
        #
        # @param fvar_raw [String] raw fvar table bytes
        # @param keep_tags [Array<String>] axis tags to retain
        # @return [AxisSelection]
        def self.from_fvar(fvar_raw, keep_tags)
          tags = FvarTable.new(fvar_raw).axis_tags
          keep = tags.each_index.select { |i| keep_tags.include?(tags[i]) }
          new(tags, keep)
        end

        # @param axis_tags [Array<String>] source axis tags in fvar order
        # @param keep_indices [Array<Integer>] source axis indices to retain
        def initialize(axis_tags, keep_indices)
          @axis_tags = axis_tags.map(&:to_s).freeze
          @old_axis_count = @axis_tags.length
          @keep_indices = keep_indices.uniq.sort.freeze
          @remap = {}
          @keep_indices.each_with_index { |old, idx| @remap[old] = idx }
          @dropped_indices = (0...@old_axis_count).reject { |i| @remap.key?(i) }.freeze
        end

        # @return [Boolean] true when every source axis is retained
        def identity?
          @keep_indices.length == @old_axis_count
        end

        # @return [Integer] number of axes retained
        def new_axis_count
          @keep_indices.length
        end

        # @param old_index [Integer] source axis index
        # @return [Boolean] true if the axis is retained
        def keep?(old_index)
          @remap.key?(old_index)
        end

        # @param old_index [Integer] source axis index
        # @return [Integer, nil] new axis index or nil when dropped
        def remap_index(old_index)
          @remap[old_index]
        end

        # @return [Array<String>] retained axis tags
        def kept_axis_tags
          @keep_indices.map { |i| @axis_tags[i] }
        end

        # @return [Array<String>] removed axis tags
        def dropped_axis_tags
          @dropped_indices.map { |i| @axis_tags[i] }
        end

        # @return [Array<Integer>] removed source axis indices
        attr_reader :dropped_indices

        # Project one axis vector onto the retained axes.
        #
        # @param vector [Array<Numeric>] source-order axis values
        # @return [Array<Numeric>]
        def project_vector(vector)
          @keep_indices.map { |i| vector[i] }
        end

        # Project a peak tuple, dropping it when it varies along a removed
        # axis (at the removed axes' default of zero such a tuple has a
        # zero scalar, so it cannot contribute to the retained design space).
        #
        # @param peak [Array<Numeric>] source-order peak values
        # @return [Array<Numeric>, nil] projected peak or nil when inactive
        def project_peak(peak)
          return nil if @dropped_indices.any? { |i| peak[i].to_i != 0 }

          project_vector(peak)
        end

        # Project a region (array of [start, peak, end] axis triples).
        #
        # @param region [Array<Array<Integer>>] source-order axis triples
        # @return [Array<Array<Integer>>, nil] projected region or nil
        def project_region(region)
          return nil if @dropped_indices.any? { |i| region[i][1].to_i != 0 }

          @keep_indices.map { |i| region[i] }
        end
      end
    end
  end
end
