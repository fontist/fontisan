# frozen_string_literal: true

module Fontisan
  # Pure per-face font facts: names (WWS, localized aliases, legacy family
  # split, style traits), kind/PANOSE/group/native CJK family, line and vertical
  # metrics (em box, BASE, ICF), feature inventory with stylistic set names,
  # and the TN 5902 instance PostScript name.
  #
  # The fact definitions and the split from font discovery/catalog policy
  # (which stays in fontist) follow the DesignCraft evaluation: DesignCraft
  # `crates/fonts` and fontisan-rs `sfnt::{names,kind,group,metrics,features,
  # psname}` are the shared reference; this module is the Ruby face of the same
  # facts so the Ruby, native and FFI tiers agree.
  module Face
    autoload :NameTable, "fontisan/face/name_table"
    autoload :Names, "fontisan/face/names"
    autoload :Kind, "fontisan/face/kind"
    autoload :Group, "fontisan/face/group"
    autoload :Metrics, "fontisan/face/metrics"
    autoload :Features, "fontisan/face/features"
    autoload :Psname, "fontisan/face/psname"
    autoload :Coverage, "fontisan/face/coverage"
    autoload :Shape, "fontisan/face/shape"

    # A face's style traits: weight (usWeightClass-style, 400 = regular) and
    # italic/oblique.
    Traits = Struct.new(:weight, :italic, keyword_init: true) do
      def italic?
        italic
      end
    end

    # Minimum and maximum axis coordinates per axis for a variable face, in
    # user units; nil for a static face.
    module_function

    # The face's name facts, or nil when it has no readable family name.
    def names(font)
      Names.read(font)
    end

    # The face's format, class and PANOSE numbers.
    def kind(font)
      Kind.kind(font)
    end

    # The face's menu group and native CJK family name.
    def group(font, family = nil)
      Group.classify(font, family)
    end

    # Line metrics at the default instance, in font units.
    def line_metrics(font)
      Metrics.line_metrics(font)
    end

    # The ideographic em box (top, bottom) in font units, y up.
    def em_box(font)
      Metrics.em_box(font)
    end

    # The em box and where it came from ("ideographic", "cap_height",
    # "assumed").
    def em_box_with_source(font)
      Metrics.em_box_with_source(font)
    end

    # The em box when the font's tables give it, nil for the 0.88 em fallback.
    def declared_em_box(font)
      Metrics.declared_em_box(font)
    end

    # The ideographic em box when the font's own tables give it.
    def ideographic_em_box(font)
      Metrics.ideographic_em_box(font)
    end

    # The ideographic character face (ICF) box (top, bottom) in font units.
    def icf_box(font)
      Metrics.icf_box(font)
    end

    # Vertical advance (down the line) of glyph +gid+ in font units.
    def v_advance(font, gid)
      Metrics.v_advance(font, gid)
    end

    # Vertical origin height of glyph +gid+ above its baseline in font units.
    def v_origin(font, gid)
      Metrics.v_origin(font, gid)
    end

    # The features the font's GSUB and GPOS tables define, with the UI names
    # of its stylistic sets (`ss01`..`ss20`).
    def features(font)
      Features.read(font)
    end

    # The TN 5902 PostScript name of the instance at +coords+; nil for a
    # static font.
    def instance_postscript_name(font, coords = {})
      Psname.instance_postscript_name(font, coords)
    end

    # Weight and italic of the default face, from OS/2 (weight class and
    # fsSelection italic/oblique), falling back to head.macStyle and the style
    # name.
    #
    # @param font [Fontisan::SfntFont]
    # @return [Traits]
    def traits(font)
      os2 = table(font, "OS/2")
      head = table(font, "head")
      post = table(font, "post")
      name = names(font)
      style = name ? name.style : ""

      weight = if os2 && os2.us_weight_class.to_i.positive?
                 os2.us_weight_class.to_i
               elsif head && (head.mac_style.to_i & 0x0001) != 0
                 700
               else
                 Names.style_weight(style)
               end

      italic = if os2 && ((os2.fs_selection.to_i & 0x0001) != 0 || (os2.fs_selection.to_i & 0x0200) != 0)
                 true
               elsif head && (head.mac_style.to_i & 0x0002) != 0
                 true
               elsif post && post.italic_angle_raw.to_i != 0
                 true
               else
                 Names.style_italic?(style)
               end
      _ = post
      Traits.new(weight: weight, italic: italic)
    end

    # Normalise a style name for comparison (alphanumeric, lowercase).
    def norm(style)
      Names.norm(style)
    end

    # The named style part of a style with axis settings.
    def base_style(style)
      Names.base_style(style)
    end

    # Do two style names name the same face?
    def same_style?(a, b)
      Names.same_style?(a, b)
    end

    # Weight implied by a style name (400 when the name says nothing).
    def style_weight(style)
      Names.style_weight(style)
    end

    # Does the style name say italic or oblique?
    def style_italic?(style)
      Names.style_italic?(style)
    end

    # How unlike two faces look by their PANOSE numbers (0 = alike); nil when
    # they share none.
    def panose_distance(a, b)
      Kind.panose_distance(a, b)
    end

    # Character coverage: does the face map +char+ to a real glyph?
    def covers?(font, char)
      Coverage.covers?(font, char)
    end

    # Glyph id for +char+ (0 = .notdef).
    def glyph_for(font, char)
      Coverage.glyph_for(font, char)
    end

    # Every mapped character and its glyph id, sorted by code point.
    def chars(font)
      Coverage.chars(font)
    end

    # A character that draws glyph +gid+, or nil.
    def char_for_glyph(font, gid)
      Coverage.char_for_glyph(font, gid)
    end

    # Number of mapped codepoints (non-.notdef).
    def codepoint_count(font)
      Coverage.codepoint_count(font)
    end

    # Sorted inclusive [start, end] codepoint ranges the face maps, adjacent
    # codepoints merged (fontisan-rs `Font::coverage_ranges`).
    def coverage_ranges(font)
      Coverage.ranges(font)
    end

    # The GSUB or GPOS table's resolved script, language system, features and
    # lookups for a shaping request (fontisan-rs `ShapeTableInfo`).
    def shape_table_info(font, table: "GSUB", script: nil, language: nil,
                         features: [], vertical: false, variations: nil)
      Shape.table_info(font, table: table, script: script, language: language,
                             features: features, vertical: vertical,
                             variations: variations)
    end

    # @api private
    def table(font, tag)
      return nil unless font.has_table?(tag)

      font.table(tag)
    rescue StandardError
      nil
    end
  end
end
