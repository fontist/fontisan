# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Resolves the layout tables (GDEF, GPOS, GSUB) of a variable font for a
      # static instance: GDEF ItemVariationStore references, GPOS VariationIndex
      # devices and GPOS/GSUB FeatureVariations.
      class LayoutInstancer
        # @param tables [Hash{String=>String}] static instance table hash
        # @param norm [Array<Float>] normalized coordinates (fvar order)
        def initialize(tables, norm)
          @tables = tables
          @norm = norm
        end

        # Rewrite GDEF/GPOS/GSUB in place.
        #
        # @return [Hash{String=>String}] the same table hash
        def resolve!
          store = resolve_gdef
          resolve_gpos(store)
          resolve_gsub
          @tables
        end

        private

        def resolve_gdef
          data = @tables["GDEF"]
          return nil unless data

          rewriter = GdefRewriter.new(data, @norm)
          store = rewriter.variation_store
          updated = rewriter.rewrite(store)
          if updated.nil?
            @tables.delete("GDEF")
          elsif !updated.equal?(data)
            @tables["GDEF"] = updated
          end
          store
        end

        def resolve_gpos(store)
          data = @tables["GPOS"]
          return unless data

          patched = GposVariationResolver.new(data, store, @norm).resolve
          @tables["GPOS"] = FeatureVariationResolver.new(patched, @norm).resolve
        end

        def resolve_gsub
          data = @tables["GSUB"]
          return unless data

          @tables["GSUB"] = FeatureVariationResolver.new(data, @norm).resolve
        end
      end
    end
  end
end
