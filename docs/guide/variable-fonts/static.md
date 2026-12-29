---
title: Static Fonts
---

# Static Fonts

Convert variable fonts to static fonts.

## Overview

Static fonts are traditional fonts with fixed designs. Converting a variable font to static creates a snapshot at specific coordinates.

## When to Use Static Fonts

- **Legacy Compatibility** — Older systems that don't support variable fonts
- **Performance** — Smaller file size for single weights
- **Simplicity** — No need for variation handling
- **Distribution** — Some platforms don't support variable fonts

## Creating Static Fonts

### At Default Coordinates

```bash
# Create static font at default variation
fontisan convert variable.ttf --to ttf --output static.ttf
```

### At Specific Coordinates

```bash
# Create static bold font
fontisan instance variable.ttf --wght 700 --output bold-static.ttf
```

### Remove Variation Data

```bash
# Explicitly remove variation tables
fontisan convert variable.ttf --to ttf --no-preserve-variation --output static.ttf
```

## API Usage

### Default Coordinates

```ruby
font = Fontisan::FontLoader.load('variable.ttf')

# Generate at default (empty hash = all default values)
writer = Fontisan::Variation::InstanceWriter.new(font)
static_font = writer.generate_instance({})

Fontisan::FontWriter.write(static_font, 'static.ttf')
```

### Specific Coordinates

```ruby
# Generate static at specific coordinates
static_bold = writer.generate_instance(wght: 700)
Fontisan::FontWriter.write(static_bold, 'bold-static.ttf')

# Generate static with multiple axes
static_condensed_bold = writer.generate_instance(wght: 700, wdth: 75)
Fontisan::FontWriter.write(static_condensed_bold, 'condensed-bold.ttf')
```

## What Gets Removed

When creating a static font, these tables are removed:

| Table | Status |
|-------|--------|
| fvar | Removed |
| gvar | Removed |
| CFF2 | Blend operators evaluated and written as a static CFF2 table |
| avar | Removed |
| HVAR | Applied to hmtx, removed |
| VVAR | Removed (vertical metric variations are not applied) |
| MVAR | Applied to OS/2, hhea, vhea, and post metrics, removed |
| cvar | Applied to cvt, removed |
| GDEF | Variation store and variation-indexed ligature carets resolved, removed if empty |
| GPOS/GSUB | VariationIndex values and matching FeatureVariations resolved |
| STAT | Removed |

## What Gets Generated

The static font contains:

| Table | Source |
|-------|--------|
| glyf | Interpolated from gvar |
| CFF2 | Interpolated from CFF2 charstrings and Private DICTs |
| hmtx | Interpolated from HVAR |
| cvt | Updated from cvar deltas |
| OS/2, hhea, vhea, post | Updated from MVAR deltas and the instance location |
| GDEF, GPOS, GSUB | Variation data resolved for the instance |
| Other tables | Copied unchanged |

## Variation Data Resolution

Static instances resolve variation data rather than leaving references to the
removed variation tables:

- **MVAR** applies standard font-wide metric deltas (OS/2 typographic and
  Windows metrics, x-height/cap-height, subscript/superscript, strikeout, and
  underline; hhea and vhea ascender/descender/line gap/caret metrics; post
  underline metrics). When OS/2 and hhea vertical metrics were originally kept
  in sync, updated OS/2 values are mirrored into hhea.
- **cvar** applies tuple deltas to `cvt ` entries.
- **GDEF** resolves format 3 ligature caret values to static coordinates and
  drops its ItemVariationStore. GDEF versions are downgraded when the store is
  removed, and GDEF is dropped if no data remains.
- **GPOS** resolves VariationIndex device tables in SinglePos (format 1),
  PairPos (formats 1 and 2), CursivePos, MarkBasePos, MarkLigPos, and
  MarkMarkPos lookups (including extension lookups) by adding the evaluated
  delta to the base value/coordinate. Anchor format 3 device references are
  resolved for the same anchor tables.
- **FeatureVariations** in GPOS and GSUB apply the first matching
  ConditionTable format 1 (axis range) substitution to the feature list;
  ConditionTable formats 2-5 are treated as non-matching. FeatureVariations
  data is removed after substitution.
- **CFF2** evaluates `blend` and `vsindex` in charstrings and Private DICTs,
  dropping variation-only keys (`Subrs`, `vsindex`, blends) and emitting static
  charstrings.

## Batch Generation

### Generate Weight Range

```ruby
font = Fontisan::FontLoader.load('variable.ttf')
writer = Fontisan::Variation::InstanceWriter.new(font)

weights = {
  'thin' => 100,
  'light' => 300,
  'regular' => 400,
  'medium' => 500,
  'semibold' => 600,
  'bold' => 700,
  'extrabold' => 800,
  'black' => 900
}

weights.each do |name, wght|
  static_font = writer.generate_instance(wght: wght)

  # Also convert to WOFF2 for web
  options = Fontisan::ConversionOptions.from_preset(:web_optimized)
  Fontisan::FontWriter.write(static_font, "#{name}.woff2", options: options)
end
```

### Generate 2D Grid

```ruby
# Generate grid of weight × width combinations
weights = [100, 400, 700]
widths = [75, 100, 125]

weights.each do |wght|
  widths.each do |wdth|
    static_font = writer.generate_instance(wght: wght, wdth: wdth)
    filename = "wght-#{wght}-wdth-#{wdth}.ttf"
    Fontisan::FontWriter.write(static_font, filename)
  end
end
```

## File Size Comparison

| Font Type | Typical Size |
|-----------|--------------|
| Variable font | 100-300 KB |
| Static (single) | 20-50 KB |
| Static (9 weights) | 180-450 KB |

Variable fonts are smaller when you need multiple variations. Static fonts are smaller for single variations.

## Quality Considerations

### Interpolation Accuracy

Static fonts are mathematically precise interpolations:

```ruby
# The interpolated outlines match the variable font exactly
# at the specified coordinates
```

### Hinting

- TrueType hints are interpolated along with outlines
- Some hint instructions may not apply to new coordinates
- Consider re-hinting after generation

### Subpixel Rendering

Static fonts may render differently than variable fonts at the same coordinates due to hinting differences.
