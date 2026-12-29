# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Blend state that drives a CFF2 CharString with a single variation
      # region active (scalar 1) and every other region inactive (scalar 0).
      #
      # Evaluating a glyph once with every region inactive yields the default
      # outline; evaluating it with region +r+ active yields default + region
      # r's deltas for pure blend/arithmetic-linear charstrings. The
      # resulting deltas reconstruct the outline at any location as
      # base + Σ(scalar_r × delta_r).
      #
      # The state also records which ItemVariationData (vsindex) subtables
      # the charstring selected, so callers only evaluate the regions the
      # glyph actually references.
      #
      # @see Fontisan::Tables::Cff2::BlendState
      class RegionBasisBlendState
        # @return [Tables::Cff2::VarStore, nil] variation store
        attr_reader :var_store

        # @return [Integer, nil] active global region index (nil = default)
        attr_reader :active_region

        # @return [Array<Integer>] ItemVariationData subtable indexes used
        attr_reader :used_store_indexes

        # @param var_store [Tables::Cff2::VarStore, nil]
        # @param active_region [Integer, nil]
        def initialize(var_store, active_region: nil)
          @var_store = var_store
          @active_region = active_region
          @store_index = 0
          @used_store_indexes = []
        end

        # Select the ItemVariationData subtable for subsequent blends.
        #
        # @param index [Integer]
        def set_store_index(index)
          value = index.to_i
          @store_index = value.negative? ? 0 : value
          @used_store_indexes << @store_index unless
            @used_store_indexes.include?(@store_index)
        end

        # @return [Integer]
        def store_index
          @store_index
        end

        # Number of regions in the selected ItemVariationData subtable.
        #
        # @return [Integer]
        def region_count
          record_used_store
          @var_store ? @var_store.region_count(@store_index) : 0
        end

        # Scalars for the selected ItemVariationData subtable: 1.0 for the
        # active global region, 0.0 otherwise.
        #
        # @return [Array<Float>]
        def scalars
          record_used_store
          return [] unless @var_store

          region_indexes(@store_index).map do |region_index|
            region_index == @active_region ? 1.0 : 0.0
          end
        end

        # Global region indexes the charstring referenced across all selected
        # ItemVariationData subtables.
        #
        # @return [Array<Integer>]
        def used_region_indexes
          return [] unless @var_store

          @used_store_indexes.flat_map { |index| region_indexes(index) }.uniq
        end

        private

        # Record that a blend consumed the currently selected subtable.
        def record_used_store
          @used_store_indexes << @store_index unless
            @used_store_indexes.include?(@store_index)
        end

        # Region indexes of one ItemVariationData subtable.
        #
        # @param store_index [Integer]
        # @return [Array<Integer>]
        def region_indexes(store_index)
          return [] unless @var_store

          @var_store.item_region_indices[store_index] || []
        end
      end
    end
  end
end
