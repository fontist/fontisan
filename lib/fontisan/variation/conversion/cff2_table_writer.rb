# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Builds a complete, valid CFF2 table from CharStrings and an optional
      # shared variation region set.
      #
      # Layout:
      #   Header (5 bytes)
      #   Top DICT
      #   Global Subr INDEX (empty)
      #   VariationStore (length-prefixed ItemVariationStore, when present)
      #   CharStrings INDEX
      #   Font DICT INDEX (one Font DICT with an empty Private DICT)
      #
      # A single Font DICT is used, so no FDSelect is required (matching the
      # corpus CFF2 fonts).
      class Cff2TableWriter
        CHARSTRINGS_OPERATOR = 17
        FONT_DICT_INDEX_OPERATOR = [12, 36].freeze
        VARIATION_STORE_OPERATOR = 24
        PRIVATE_OPERATOR = 18

        # @param charstrings [Array<String>] per-glyph CharString bytes
        # @param regions [RegionSet, nil] shared regions (nil = static CFF2)
        # @param item_region_subsets [Array<Array<Integer>>, nil] region
        #   indexes of each ItemVariationData subtable; defaults to one
        #   subtable selecting every region
        # @return [String] CFF2 table bytes
        def self.build(charstrings:, regions: nil, item_region_subsets: nil)
          new(charstrings, regions, item_region_subsets).build
        end

        # @param charstrings [Array<String>]
        # @param regions [RegionSet, nil]
        # @param item_region_subsets [Array<Array<Integer>>, nil]
        def initialize(charstrings, regions, item_region_subsets = nil)
          @charstrings = charstrings
          @regions = regions
          @item_region_subsets = item_region_subsets
        end

        # @return [String]
        def build
          @global_subr_index = Tables::Cff2::IndexBuilder.build([])
          @charstrings_index = Tables::Cff2::IndexBuilder.build(@charstrings)
          font_dict = Tables::Cff2::DictEncoder.encode_entry([0, 0],
                                                             PRIVATE_OPERATOR)
          @font_dict_index = Tables::Cff2::IndexBuilder.build([font_dict])
          @var_store = build_var_store
          layout = converge_layout
          assemble(layout)
        end

        private

        # Build the length-prefixed ItemVariationStore used by CFF2 Top DICT
        # operator 24: one ItemVariationData per region subset, each holding
        # its region indexes and no items (the deltas live in the
        # CharStrings).
        def build_var_store
          return nil unless @regions&.size&.positive?

          subsets = @item_region_subsets ||
            [(0...@regions.size).to_a]
          return nil if subsets.empty?

          region_list = [@regions.axis_count, @regions.size].pack("nn")
          @regions.regions.each do |region|
            region.to_axis_triples.each do |start, peak, finish|
              region_list << [f2dot14(start), f2dot14(peak),
                              f2dot14(finish)].pack("s>3")
            end
          end

          header_size = 8 + (subsets.length * 4)
          region_list_offset = header_size
          data_offset = region_list_offset + region_list.bytesize
          data_blobs = []
          data_offsets = []
          subsets.each do |region_indexes|
            data_offsets << data_offset
            blob = [0, 0, region_indexes.length].pack("nnn")
            blob << region_indexes.pack("n*")
            data_blobs << blob
            data_offset += blob.bytesize
          end

          store = [1].pack("n")
          store << [region_list_offset].pack("N")
          store << [subsets.length].pack("n")
          store << data_offsets.pack("N*")
          store << region_list
          store << data_blobs.join
          [store.bytesize].pack("n") << store
        end

        # Encode the Top DICT with the given section offsets.
        def encode_top_dict(charstrings_offset:, font_dict_index_offset:,
variation_store_offset:)
          dict = +""
          dict << Tables::Cff2::DictEncoder.encode_entry(
            [charstrings_offset], CHARSTRINGS_OPERATOR
          )
          dict << Tables::Cff2::DictEncoder.encode_entry(
            [font_dict_index_offset], FONT_DICT_INDEX_OPERATOR
          )
          if variation_store_offset
            dict << Tables::Cff2::DictEncoder.encode_entry(
              [variation_store_offset], VARIATION_STORE_OPERATOR
            )
          end
          dict
        end

        # Compute section offsets for a given Top DICT.
        def compute_layout(top_dict)
          global_subr_offset = 5 + top_dict.bytesize
          post_global = global_subr_offset + @global_subr_index.bytesize
          if @var_store
            variation_store_offset = post_global
            charstrings_offset = variation_store_offset + @var_store.bytesize
          else
            variation_store_offset = nil
            charstrings_offset = post_global
          end
          font_dict_index_offset = charstrings_offset + @charstrings_index.bytesize

          {
            top_dict: top_dict,
            charstrings_offset: charstrings_offset,
            font_dict_index_offset: font_dict_index_offset,
            variation_store_offset: variation_store_offset,
          }
        end

        # Iterate until the Top DICT's encoded size no longer moves the
        # offsets it encodes.
        def converge_layout
          top_dict = encode_top_dict(
            charstrings_offset: 0,
            font_dict_index_offset: 0,
            variation_store_offset: @var_store ? 0 : nil,
          )
          layout = compute_layout(top_dict)

          10.times do
            top_dict = encode_top_dict(
              charstrings_offset: layout[:charstrings_offset],
              font_dict_index_offset: layout[:font_dict_index_offset],
              variation_store_offset: layout[:variation_store_offset],
            )
            next_layout = compute_layout(top_dict)
            break if same_offsets?(layout, next_layout)

            layout = next_layout
          end

          final_dict = encode_top_dict(
            charstrings_offset: layout[:charstrings_offset],
            font_dict_index_offset: layout[:font_dict_index_offset],
            variation_store_offset: layout[:variation_store_offset],
          )
          compute_layout(final_dict)
        end

        def same_offsets?(first, second)
          first[:charstrings_offset] == second[:charstrings_offset] &&
            first[:font_dict_index_offset] ==
              second[:font_dict_index_offset] &&
            first[:variation_store_offset] ==
              second[:variation_store_offset]
        end

        # Assemble the table bytes from the converged layout.
        def assemble(layout)
          output = +""
          output << Tables::Cff2::Header.build(
            top_dict_size: layout[:top_dict].bytesize,
          )
          output << layout[:top_dict]
          output << @global_subr_index
          output << @var_store if @var_store
          output << @charstrings_index
          output << @font_dict_index
          output
        end

        # Quantize a normalized coordinate to F2DOT14.
        def f2dot14(value)
          (value.to_f * 16_384).round.clamp(-16_384, 16_384)
        end
      end
    end
  end
end
