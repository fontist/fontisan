# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Converts a variable TrueType font (glyf + gvar) to a variable
      # OpenType/CFF2 font.
      #
      # Outline variation is preserved: every gvar tuple region becomes a
      # shared CFF2 VarStore region, and each glyph's IUP-expanded point
      # deltas are carried on the CharString operands as blend operators.
      # Composites are flattened into cubic outlines. Advance-width variation
      # is carried by HVAR: the source HVAR is copied, or one is synthesized
      # from gvar phantom point deltas when the source has none.
      #
      # Tables that are independent of the outline format (fvar, avar,
      # STAT, HVAR, VVAR, MVAR, cmap, layout, name, OS/2, post, ...) are
      # copied. TrueType-only tables (glyf, loca, gvar, cvar) are removed;
      # cvar/CVT variation and TrueType instructions are not representable
      # in CFF2 (documented lossy part of TTF→CFF2 conversion).
      class TtfToCff2
        EXCLUDED_TABLES = %w[glyf loca gvar cvar CFF CFF2].freeze
        VARIATION_TABLES = %w[fvar avar STAT HVAR VVAR MVAR].freeze

        # @param tables [Hash<String, String>] source font tables
        # @param preserve_variation [Boolean] preserve variation data
        #   (false builds a static default-outline CFF2 font)
        def initialize(tables, preserve_variation: true)
          @tables = tables
          @preserve_variation = preserve_variation
        end

        # @return [Hash<String, String>] CFF2 font tables
        def convert
          geometry = TrueTypeGeometry.new(@tables)
          region_set = geometry.region_set
          charstrings, subsets = build_charstrings(geometry, region_set.size)

          excluded = EXCLUDED_TABLES.dup
          excluded.concat(VARIATION_TABLES) unless @preserve_variation
          result = {}
          @tables.each do |tag, data|
            next if excluded.include?(tag)
            next if tag == "HVAR"

            result[tag] = data if data
          end

          regions = subsets.empty? ? nil : region_set
          result["CFF2"] = Cff2TableWriter.build(
            charstrings: charstrings,
            regions: regions,
            item_region_subsets: subsets,
          )
          result["maxp"] = build_maxp(geometry.num_glyphs)
          result["head"] = build_head(@tables["head"])

          hvar = build_hvar(geometry)
          result["HVAR"] = hvar if hvar
          result
        end

        private

        # Build CFF2 CharStrings for every glyph, assigning each glyph's used
        # region subset to an ItemVariationData subtable (selected with
        # vsindex) so blends only carry the deltas the glyph uses. Returns
        # [charstrings, region_subsets].
        def build_charstrings(geometry, region_count)
          charstrings = []
          subsets = []
          subset_index = {}
          geometry.num_glyphs.times do |glyph_id|
            glyph = geometry.flatten_glyph(glyph_id)
            path = CubicVariablePath.from_flattened(glyph)
            unless @preserve_variation
              charstrings << Cff2CharStringWriter.encode(
                default_only(path.commands), 0
              )
              next
            end

            used = used_regions(path, region_count)
            if used.empty?
              charstrings << Cff2CharStringWriter.encode(path.commands, 0)
              next
            end

            index = subset_index[used]
            unless index
              index = subsets.length
              subset_index[used] = index
              subsets << used
            end
            charstrings << Cff2CharStringWriter.encode(
              path.commands, used.length,
              region_indexes: used, vsindex: index
            )
          end
          [charstrings, subsets]
        end

        # Strip region deltas from cubic commands (static default outline).
        def default_only(commands)
          commands.map do |command|
            stripped = { type: command[:type] }
            CubicVariablePath::COORD_KEYS.fetch(command[:type]).each do |key|
              value = command[key]
              stripped[key] = BlendedNumber.new(value.base, [])
            end
            stripped
          end
        end

        # Sorted global region indexes with any non-zero delta in +path+.
        def used_regions(path, region_count)
          used = Array.new(region_count, false)
          path.commands.each do |command|
            CubicVariablePath::COORD_KEYS.fetch(command[:type]).each do |key|
              command[key].deltas.each_with_index do |delta, region|
                used[region] = true unless delta.zero?
              end
            end
          end
          used.each_index.select { |index| used[index] }
        end

        # maxp version 0.5 (CFF outlines): version + numGlyphs.
        def build_maxp(num_glyphs)
          [0x00005000, num_glyphs].pack("Nn")
        end

        # Copy head and clear indexToLocFormat (irrelevant for CFF2).
        def build_head(head)
          unless head && head.bytesize >= 52
            raise Fontisan::MissingTableError,
                  "TrueType font missing head table"
          end

          data = head.dup
          data[50, 2] = [0].pack("n")
          data
        end

        # Carry HVAR: copy an existing table, or synthesize one from gvar
        # phantom point deltas when none exists.
        def build_hvar(geometry)
          return nil unless @preserve_variation

          existing = @tables["HVAR"]
          return existing if existing && !existing.empty?
          return nil unless geometry.advance_variation?

          advance_deltas = geometry.advance_deltas_all.map do |row|
            row.map(&:round)
          end
          HvarTableWriter.build(
            regions: geometry.region_set,
            advance_deltas: advance_deltas,
          )
        end
      end
    end
  end
end
