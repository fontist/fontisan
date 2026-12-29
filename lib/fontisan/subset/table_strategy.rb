# frozen_string_literal: true

# Autoload hub for the Fontisan::Subset::TableStrategy namespace.
#
# Each table tag handled by the subsetter has a corresponding strategy
# class (e.g. `TableStrategy::Maxp` for the "maxp" tag). Strategies are
# stateless — they receive a [SubsetContext] + tag + table and return
# the subset table's binary bytes. Unknown tags fall back to
# [TableStrategy::PassThrough], which preserves the source bytes.
#
# Registering a new tag is a one-line change: add the autoload here and
# an entry in REGISTRY. No edits to TableSubsetter required (Open/Closed).

module Fontisan
  module Subset
    module TableStrategy
      autoload :Avar, "fontisan/subset/table_strategy/avar"
      autoload :Base, "fontisan/subset/table_strategy/base"
      autoload :Cblc, "fontisan/subset/table_strategy/cblc"
      autoload :Cbdt, "fontisan/subset/table_strategy/cbdt"
      autoload :Cff, "fontisan/subset/table_strategy/cff"
      autoload :Cff2, "fontisan/subset/table_strategy/cff2"
      autoload :Cmap, "fontisan/subset/table_strategy/cmap"
      autoload :Colr, "fontisan/subset/table_strategy/colr"
      autoload :Cpal, "fontisan/subset/table_strategy/cpal"
      autoload :ColorBitmapPlacement,
               "fontisan/subset/table_strategy/color_bitmap_placement"
      autoload :ColorBitmapStrikePlan,
               "fontisan/subset/table_strategy/color_bitmap_strike_plan"
      autoload :ColorBitmapSubsetPlan,
               "fontisan/subset/table_strategy/color_bitmap_subset_plan"
      autoload :ColorBitmapSubsetter,
               "fontisan/subset/table_strategy/color_bitmap_subsetter"
      autoload :ColorBitmapSubtablePlan,
               "fontisan/subset/table_strategy/color_bitmap_subtable_plan"
      autoload :Cvar, "fontisan/subset/table_strategy/cvar"
      autoload :Fvar, "fontisan/subset/table_strategy/fvar"
      autoload :Gdef, "fontisan/subset/table_strategy/gdef"
      autoload :Gpos, "fontisan/subset/table_strategy/gpos"
      autoload :Gsub, "fontisan/subset/table_strategy/gsub"
      autoload :Gvar, "fontisan/subset/table_strategy/gvar"
      autoload :Glyf, "fontisan/subset/table_strategy/glyf"
      autoload :GlyfLocaBuilder,
               "fontisan/subset/table_strategy/glyf_loca_builder"
      autoload :Head, "fontisan/subset/table_strategy/head"
      autoload :Hhea, "fontisan/subset/table_strategy/hhea"
      autoload :Hmtx, "fontisan/subset/table_strategy/hmtx"
      autoload :Hvar, "fontisan/subset/table_strategy/hvar"
      autoload :Jstf, "fontisan/subset/table_strategy/jstf"
      autoload :Kern, "fontisan/subset/table_strategy/kern"
      autoload :Loca, "fontisan/subset/table_strategy/loca"
      autoload :MathTable, "fontisan/subset/table_strategy/math_table"
      autoload :Maxp, "fontisan/subset/table_strategy/maxp"
      autoload :Mvar, "fontisan/subset/table_strategy/mvar"
      autoload :Name, "fontisan/subset/table_strategy/name"
      autoload :Os2, "fontisan/subset/table_strategy/os2"
      autoload :PassThrough, "fontisan/subset/table_strategy/pass_through"
      autoload :Post, "fontisan/subset/table_strategy/post"
      autoload :RawBytes, "fontisan/subset/table_strategy/raw_bytes"
      autoload :Sbix, "fontisan/subset/table_strategy/sbix"
      autoload :Stat, "fontisan/subset/table_strategy/stat"
      autoload :Svg, "fontisan/subset/table_strategy/svg"
      autoload :Vhea, "fontisan/subset/table_strategy/vhea"
      autoload :Vmtx, "fontisan/subset/table_strategy/vmtx"
      autoload :Vorg, "fontisan/subset/table_strategy/vorg"
      autoload :Vvar, "fontisan/subset/table_strategy/vvar"

      # Tag → strategy class name (resolved lazily via const_get to keep
      # this file loadable in any order). Add new subsetting logic by
      # adding one autoload + one entry here, plus a strategy file under
      # `lib/fontisan/subset/table_strategy/`.
      REGISTRY = {
        "maxp" => :Maxp,
        "hhea" => :Hhea,
        "hmtx" => :Hmtx,
        "loca" => :Loca,
        "glyf" => :Glyf,
        "cmap" => :Cmap,
        "post" => :Post,
        "name" => :Name,
        "head" => :Head,
        "OS/2" => :Os2,
        "CFF " => :Cff,
        "CFF2" => :Cff2,
        "CBDT" => :Cbdt,
        "CBLC" => :Cblc,
        "GSUB" => :Gsub,
        "GPOS" => :Gpos,
        "GDEF" => :Gdef,
        "vhea" => :Vhea,
        "vmtx" => :Vmtx,
        "kern" => :Kern,
        "BASE" => :Base,
        "JSTF" => :Jstf,
        "VORG" => :Vorg,
        "MATH" => :MathTable,
        "COLR" => :Colr,
        "CPAL" => :Cpal,
        "SVG " => :Svg,
        "sbix" => :Sbix,
        "fvar" => :Fvar,
        "avar" => :Avar,
        "STAT" => :Stat,
        "gvar" => :Gvar,
        "cvar" => :Cvar,
        "HVAR" => :Hvar,
        "VVAR" => :Vvar,
        "MVAR" => :Mvar,
      }.freeze

      # Resolve a table tag to its strategy class. Returns PassThrough
      # for any tag without an explicit registration.
      #
      # @param tag [String] OpenType table tag (e.g. "maxp", "CBDT")
      # @return [Class] a strategy class responding to `.call`
      def self.for(tag)
        const_name = REGISTRY[tag]
        return PassThrough unless const_name

        const_get(const_name)
      end
    end
  end
end
