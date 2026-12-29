# frozen_string_literal: true

module Fontisan
  module Tables
    class Cff2
      # Current blend state for one CFF2 charstring: the selected
      # ItemVariationData store index and the region scalars at the
      # evaluation location (the default location unless given).
      class BlendState
        def initialize(var_store, coords = nil)
          @var_store = var_store
          @coords = coords
          @store_index = 0
        end

        # Select the ItemVariationData subtable the next `blend` uses.
        def set_store_index(index)
          index = index.to_i
          @store_index = index.negative? ? 0 : index
        end

        # Number of regions in the current ItemVariationData subtable.
        def region_count
          @var_store ? @var_store.region_count(@store_index) : 0
        end

        # Region scalars of the current ItemVariationData subtable.
        def scalars
          @var_store ? @var_store.scalars(@store_index, @coords) : []
        end
      end
    end
  end
end
