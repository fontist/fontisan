# frozen_string_literal: true

module Fontisan
  module Ufo
    module Compile
      # Builds the OpenType CFF2 table from UFO glyphs.
      #
      # CFF2 is simpler than CFF1: no Name INDEX, String INDEX, Encoding,
      # or Charset. The Top DICT references CharStrings and a Font DICT
      # INDEX (which wraps at least one Font DICT pointing to a Private
      # DICT).
      #
      # Layout (static font, single Font DICT, empty Private DICT):
      #
      #   Header (5 bytes)
      #   Top DICT (variable — offsets to CharStrings + Font DICT INDEX)
      #   Global Subr INDEX (populated when charstring subroutinization
      #     finds repeated fragments; otherwise empty)
      #   VariationStore (variable fonts only; uint16 length prefix +
      #     ItemVariationStore)
      #   CharStrings INDEX (variable)
      #   Font DICT INDEX (variable — wraps one Font DICT)
      #     Font DICT: DICT with Private operator [0, 0] (empty Private)
      #
      # The Top DICT offsets depend on the Top DICT's own size — a
      # circular dependency resolved with fixed-point iteration (the
      # same pattern as the CFF1 builder).
      #
      # Variation regions are derived from each master's normalized
      # design-space location via {Cff2Regions}, matching
      # fontTools.varLib.models.VariationModel support construction.
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/cff2
      module Cff2
        # CFF2 Top DICT operator encodings.
        CHARSTRINGS_OPERATOR = 17 # 0x11
        VARIATION_STORE_OPERATOR = 24 # 0x18
        FONT_DICT_INDEX_OPERATOR = [12, 36].freeze # 0x0C24
        PRIVATE_OPERATOR = 18 # 0x12

        # @param font [Fontisan::Ufo::Font]
        # @param glyphs [Array<Fontisan::Ufo::Glyph>] in gid order
        # @param masters [Array<Hash>, nil] variation masters for variable
        #   CFF2. Each hash: { font:, location: } (normalized design-space
        #   location as a Hash of axis tag => value, or an Array of
        #   normalized values). The legacy { font:, axes: } form is
        #   accepted too. When present, charstrings emit blend operators
        #   and a VariationStore is embedded.
        # @param axis_count [Integer, nil] number of variation axes
        # @param variation_store [String, nil] ItemVariationStore bytes
        #   for variable CFF2 fonts. When present, embedded between the
        #   GlobalSubr INDEX and CharStrings INDEX, and referenced from
        #   the Top DICT via operator 24.
        # @param axes [Array<Hash>, nil] fvar axis definitions (axis order
        #   for tag-keyed master locations)
        # @param subroutinize [Boolean] extract repeated charstring
        #   fragments into the GlobalSubr INDEX and emit callgsubr
        #   operands (default true)
        # @return [String] CFF2 table bytes
        def self.build(font, glyphs:, masters: nil, axis_count: nil,
                       variation_store: nil, axes: nil, subroutinize: true)
          if masters&.any?
            build_variable(font, glyphs, masters, axis_count, axes: axes,
                                                              subroutinize: subroutinize)
          else
            build_static(font, glyphs, variation_store:,
                                       subroutinize: subroutinize)
          end
        end

        # Build a static CFF2 table (no variation data).
        def self.build_static(font, glyphs, variation_store:,
                              subroutinize: true)
          charstrings = glyphs.map { |g| charstring_for(g) }
          charstrings, global_subr_index = subroutinize_charstrings(
            charstrings, enabled: subroutinize, num_regions: nil
          )
          font_dict = build_font_dict(private_size: 0, private_offset: 0)
          font_dict_index = Tables::Cff2::IndexBuilder.build([font_dict])
          vs_bytes = embed_variation_store(variation_store)

          layout = converge_layout(
            charstrings:, global_subr_index:, font_dict_index:,
            variation_store: vs_bytes
          )
          assemble(layout:)
        end

        # Build a variable CFF2 table with blend operators and a VStore.
        #
        # Regions are derived from each master's normalized location.
        # Model delta weights are passed to the charstring builder so
        # overlapping supports interpolate correctly.
        def self.build_variable(font, glyphs, masters, axis_count,
                                axes: nil, subroutinize: true)
          model = Cff2Regions.build(masters, axis_count: axis_count,
                                             axes: axes)
          regions = model[:regions]
          num_regions = regions.size
          if num_regions.zero?
            return build_static(font, glyphs, variation_store: nil,
                                              subroutinize: subroutinize)
          end

          vstore = serialize_variation_store(regions, model[:axis_count])
          ordered_masters = model[:masters]
          delta_weights = model[:delta_weights]

          master_glyph_sets = ordered_masters.map do |master|
            master_font = master_font_for(master)
            { font: master_font, by_name: master_font.glyphs }
          end

          charstrings = glyphs.map do |glyph|
            master_outlines = master_glyph_sets.filter_map do |mg|
              mg[:by_name][glyph.name]&.to_outline
            end

            if master_outlines.size == num_regions && glyph.contours.any?
              Tables::Cff::Cff2CharStringBuilder.build_variable(
                glyph.to_outline,
                master_outlines: master_outlines,
                num_regions: num_regions,
                delta_weights: delta_weights,
              )
            else
              charstring_for(glyph)
            end
          end

          charstrings, global_subr_index = subroutinize_charstrings(
            charstrings, enabled: subroutinize, num_regions: num_regions
          )
          font_dict = build_font_dict(private_size: 0, private_offset: 0)
          font_dict_index = Tables::Cff2::IndexBuilder.build([font_dict])

          layout = converge_layout(
            charstrings:, global_subr_index:, font_dict_index:,
            variation_store: embed_variation_store(vstore)
          )
          assemble(layout:)
        end

        # Derive variation regions from master locations.
        #
        # @param masters [Array<Hash>] master specs
        # @param axis_count [Integer, nil] number of axes
        # @param axes [Array<Hash>, nil] fvar axis definitions
        # @return [Array<Array<Hash>>] one region per unique master, each
        #   an Array of per-axis { start:, peak:, end: } hashes
        def self.variation_regions(masters, axis_count = nil, axes: nil)
          Cff2Regions.build(masters, axis_count: axis_count,
                                     axes: axes)[:regions]
        end

        # Build the ItemVariationStore for CFF2 (without the CFF2 length
        # prefix): one region per unique master, each peaking at the
        # master's design-space location.
        def self.build_variation_store(masters, axis_count, axes: nil)
          model = Cff2Regions.build(masters, axis_count: axis_count,
                                             axes: axes)
          serialize_variation_store(model[:regions], model[:axis_count])
        end

        # Serialize an ItemVariationStore from region definitions.
        # @param regions [Array<Array<Hash>>] per region, per axis triples
        # @param axis_count [Integer]
        # @return [String]
        def self.serialize_variation_store(regions, axis_count)
          region_list = serialize_region_list(regions, axis_count)
          # One ItemVariationData with all regions referenced but zero items.
          # The actual deltas live in charstrings (pushed via blend operands).
          var_data = serialize_empty_variation_data(regions.size)

          header_size = 8
          offsets_array_size = 4
          region_list_offset = header_size + offsets_array_size
          var_data_offset = region_list_offset + region_list.bytesize

          store = +""
          store << [1].pack("n")
          store << [region_list_offset].pack("N")
          store << [1].pack("n")
          store << [var_data_offset].pack("N")
          store << region_list
          store << var_data
          # CFF2 embeds the ItemVariationStore with a uint16 byte-length
          # prefix (TN 5177); Top DICT operator 24 points at the prefix.
          [store.bytesize].pack("n") + store
        end

        # CFF2 embeds the ItemVariationStore with a leading uint16 length
        # (0xFFFF means "to the end of the table").
        # @param store [String, nil] raw ItemVariationStore bytes
        # @return [String, nil] CFF2-embedded variation store bytes
        def self.embed_variation_store(store)
          return nil if store.nil?

          bytes = store.b
          length = [bytes.bytesize, 0xFFFF].min
          [length].pack("n") + bytes
        end

        def self.serialize_region_list(regions, axis_count)
          io = +""
          io << [axis_count].pack("n")
          io << [regions.size].pack("n")
          regions.each do |region|
            region.each do |coords|
              io << [f2dot14(coords[:start]), f2dot14(coords[:peak]),
                     f2dot14(coords[:end])].pack("nnn")
            end
          end
          io
        end

        # Serialize an ItemVariationData with all regions referenced but
        # zero items. CFF2 charstrings push their own deltas via blend.
        def self.serialize_empty_variation_data(region_count)
          io = +""
          io << [0].pack("n")               # itemCount = 0
          io << [region_count].pack("n")    # shortDeltaCount
          io << [region_count].pack("n")    # regionIndexCount
          region_count.times { |i| io << [i].pack("n") }
          io
        end

        def self.f2dot14(value)
          (value.to_f * 16384).to_i.clamp(-16384, 16384)
        end

        # ---------- charstring per-glyph ----------

        def self.charstring_for(glyph)
          return empty_charstring if glyph.contours.empty?

          builder = Tables::Cff::Cff2CharStringBuilder.new
          builder.build(glyph.to_outline)
        rescue StandardError
          empty_charstring
        end

        def self.empty_charstring
          Tables::Cff::Cff2CharStringBuilder.new.build_empty
        end

        def self.master_font_for(master)
          if master.is_a?(Hash)
            master[:font] || master["font"]
          else
            master
          end
        end

        # Subroutinize charstrings into the GlobalSubr INDEX. Returns the
        # (possibly rewritten) charstrings and the serialized INDEX.
        def self.subroutinize_charstrings(charstrings, enabled:, num_regions:)
          return [charstrings, empty_global_subr_index] unless enabled

          result = Cff2Subrs.subroutinize(
            charstrings, type: :global, num_regions: num_regions
          )
          subrs = result[:subrs]
          index = subrs.empty? ? empty_global_subr_index : Cff2Subrs.build_index(subrs)
          [result[:charstrings], index]
        end

        # ---------- DICT encoding ----------

        # Encode the Top DICT with offsets to CharStrings, Font DICT INDEX,
        # and optionally VariationStore.
        def self.encode_top_dict(charstrings_offset:, font_dict_index_offset:,
                                 variation_store_offset: nil)
          io = +""
          io << Tables::Cff2::DictEncoder.encode_entry(
            [charstrings_offset], CHARSTRINGS_OPERATOR
          )
          io << Tables::Cff2::DictEncoder.encode_entry(
            [font_dict_index_offset], FONT_DICT_INDEX_OPERATOR
          )
          if variation_store_offset
            io << Tables::Cff2::DictEncoder.encode_entry(
              [variation_store_offset], VARIATION_STORE_OPERATOR
            )
          end
          io
        end

        # Encode a Font DICT: just the Private operator [size, offset].
        def self.build_font_dict(private_size:, private_offset:)
          Tables::Cff2::DictEncoder.encode_entry(
            [private_size, private_offset], PRIVATE_OPERATOR
          )
        end

        # ---------- layout ----------

        # Compute byte offsets for each section. The Top DICT's size
        # determines where the Global Subr INDEX starts, which cascades
        # to all subsequent offsets. When a VariationStore is present,
        # it sits between the GlobalSubr INDEX and the CharStrings INDEX.
        def self.compute_layout(top_dict:, charstrings:, global_subr_index:,
                                font_dict_index:, variation_store: nil)
          charstrings_index = Tables::Cff2::IndexBuilder.build(charstrings)

          header_size = Tables::Cff2::Header::HEADER_SIZE
          global_subr_offset = header_size + top_dict.bytesize
          post_global_subr = global_subr_offset + global_subr_index.bytesize

          if variation_store
            variation_store_offset = post_global_subr
            charstrings_offset = variation_store_offset + variation_store.bytesize
          else
            variation_store_offset = nil
            charstrings_offset = post_global_subr
          end
          font_dict_index_offset = charstrings_offset + charstrings_index.bytesize

          {
            top_dict: top_dict,
            charstrings_index: charstrings_index,
            global_subr_index: global_subr_index,
            font_dict_index: font_dict_index,
            variation_store: variation_store,
            variation_store_offset: variation_store_offset,
            charstrings_offset: charstrings_offset,
            font_dict_index_offset: font_dict_index_offset,
          }
        end

        # Iteratively encode the Top DICT and recompute offsets until the
        # layout stabilizes. After convergence, performs one final
        # encode + compute pass so +layout[:top_dict]+ carries the
        # converged offsets (not the stale initial placeholder).
        def self.converge_layout(charstrings:, global_subr_index:,
                                 font_dict_index:, variation_store: nil)
          has_vs = !variation_store.nil?
          top_dict = encode_top_dict(
            charstrings_offset: 0, font_dict_index_offset: 0,
            variation_store_offset: has_vs ? 0 : nil
          )
          layout = compute_layout(top_dict:, charstrings:, global_subr_index:,
                                  font_dict_index:, variation_store:)

          10.times do
            top_dict = encode_top_dict(
              charstrings_offset: layout[:charstrings_offset],
              font_dict_index_offset: layout[:font_dict_index_offset],
              variation_store_offset: layout[:variation_store_offset],
            )
            next_layout = compute_layout(top_dict:, charstrings:, global_subr_index:,
                                         font_dict_index:, variation_store:)
            break if same_offsets?(layout, next_layout)

            layout = next_layout
          end

          # Final encode ensures layout[:top_dict] matches converged offsets
          final_td = encode_top_dict(
            charstrings_offset: layout[:charstrings_offset],
            font_dict_index_offset: layout[:font_dict_index_offset],
            variation_store_offset: layout[:variation_store_offset],
          )
          compute_layout(top_dict: final_td, charstrings:, global_subr_index:,
                         font_dict_index:, variation_store:)
        end

        def self.same_offsets?(a, b)
          a[:charstrings_offset] == b[:charstrings_offset] &&
            a[:font_dict_index_offset] == b[:font_dict_index_offset] &&
            a[:variation_store_offset] == b[:variation_store_offset]
        end

        def self.empty_global_subr_index
          Tables::Cff2::IndexBuilder.build([])
        end

        # ---------- assembly ----------

        def self.assemble(layout:)
          io = +""
          io << Tables::Cff2::Header.build(top_dict_size: layout[:top_dict].bytesize)
          io << layout[:top_dict]
          io << layout[:global_subr_index]
          io << layout[:variation_store] if layout[:variation_store]
          io << layout[:charstrings_index]
          io << layout[:font_dict_index]
          io
        end

        private_class_method :charstring_for, :empty_charstring,
                             :master_font_for, :subroutinize_charstrings,
                             :encode_top_dict, :build_font_dict,
                             :compute_layout, :converge_layout,
                             :same_offsets?,
                             :empty_global_subr_index, :assemble,
                             :build_static, :build_variable,
                             :serialize_region_list,
                             :serialize_empty_variation_data, :f2dot14
      end
    end
  end
end
