# Changelog

All notable changes to Fontisan will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Engine pin refreshed to fontisan-rs 0.1.9 (rev fafe809): own-engine
  complex-script shaping (Arabic joining, mark reordering, Indic reordering,
  AAT `morx`/`mort`/`kern`), best-Unicode cmap selection (format 12 preferred
  over format 4), `ShapeLimits` scaling and options, HVAR/VVAR variations and
  shaping performance work. The C ABI stays ABI 3 ops 17-20; `OP_FACE_FACTS`
  adds `coverage.ranges` additively: sorted inclusive `[start, end]` codepoint
  ranges (capped at 8,192, with `coverage.ranges_truncated` when more).
  `Reference.facts` now carries `coverage.ranges`, and `Fontisan::Face`
  (`codepoint_count`, `coverage_ranges`, `glyph_for`, `covers?`, `chars`,
  `char_for_glyph`) reads the best Unicode cmap like the engine, so the Ruby
  and Rust tiers stay byte-identical. The ci facts goldens carry the ranges.
- Face facts on the native and FFI engine tiers: `Reference.facts` and
  `Reference.instance_postscript_name` are served through the engine's
  `OP_FACE_FACTS` (17) and `OP_INSTANCE_PSNAME` (18) operations, introduced
  with fontisan-rs 0.1.8 (rev 166afbd); the engine pin is refreshed to 0.1.9
  above.
- Per-face font facts (#576): `Fontisan::Face` (names with WWS/localized
  aliases/legacy family split and style traits, kind/PANOSE/menu group/native
  CJK family, line metrics, vertical metrics with `vmtx`/`VORG`, em box from
  `BASE` and the ICF box, feature inventory with `ss01`..`ss20` names, TN 5902
  instance PostScript names, character coverage and `ShapeTableInfo` layout
  resolution), the new `vhea`/`vmtx`/`VORG`/`BASE`/`meta` table parsers, and
  the path-based `Reference.facts` / `Reference.instance_postscript_name`
  operations with parity goldens (`corpus/goldens/facts`).
- Unified, model-driven validation (`Fontisan::Validation::Runner`, #452):
  19 YAML profiles (`default`, `production`, `web`, `fontspector`,
  `spec_compliance`, …) byte-identical to the Rust engine's profile data,
  built from 17 requirement types (generic model requirements over the typed
  table models, semantic requirements, and named audit checks). Entry points
  share the runner: `Fontisan.validate(path, profile:)`, CLI
  `fontisan validate --profile` / `--list`, `Reference.audit(validate:)`, and
  `Scan` (`indexability`). The native and FFI tiers serve the same profiles.
- Ractor support (#453): the Ruby tier and the facade (`Fontisan.info`,
  `Fontisan.validate`, `Reference.*`) run inside non-main Ractors.
  `lib/fontisan/ractor_support.rb` freezes the BinData and Lutaml
  caches/snapshots the workers read, and the engine gate records
  Ractor-local served/counter state without touching main-Ractor state.
- Context enclosure (#1): `Fontisan::Context` owns per-caller mutable state
  (logger, configuration, cache, engine runtime, native/FFI probe handles).
  `Fontisan.context` returns the Ractor-local default Context;
  `Fontisan.with_context` and an explicit `context:` keyword on the public
  API (`Fontisan.info/convert/scan/validate`, `Reference.*`,
  `FontLoader.load/load_collection`, `Scan.call`, `Validation::Runner`
  entry points) select another Context without leaking state across Ractors.

- Engine parity close-out (#192): the WOFF encode serves from the engine
  byte-identically to the Ruby tier's libz (fontisan-rs ports zlib 1.3.1's
  level-6 deflate in pure Rust); a single font to a collection target
  (`ttc`, `otc`, `dfont`) and a dfont source reproduce Ruby's exact errors;
  collections convert to `dfont`; an outline-less collection member raises
  Ruby's "Font has neither glyf nor CFF table". The capability matrix in
  `docs/guide/engines.md` now marks no `convert` surface Ruby-only.
- COLR v1 colour glyphs: `Tables::Colr` parses the v1 header, BaseGlyphList,
  LayerList, ClipList (ClipBox formats 1/2) and Paint formats 1-32 including
  `PaintVar*` / `VarColorLine` / `VarAffine2x3` variation references;
  `paint_for_glyph` and `paint_for_layer` expose the resolved paint graph and
  `validate_references` reports out-of-range glyph and palette references,
  ordering / overlap problems, unresolved paints and `varIndexBase` overflows
  (the `strict` validation profile surfaces them through `strict_spec`).
  Static instancing resolves the COLR v1 variation data and rewrites the table
  as a static version 1 table; `Reference.read` carries the parsed table in a
  `colr` section when the COLR table is available, identically on the Ruby,
  native and FFI tiers.

### Fixed

- A CFF source converted to `type1` (PFB) stays with the Ruby tier. The engine
  tier's CFF walk writes an `hsbw` width of 0 where the Ruby tier writes the
  glyph's own width, so the served bytes were not the reference tier's:
  measured at engine rev 89c64de, `SourceSans3-Regular.otf` differs in 62 of
  2478 charstrings (43 of them in the width alone) and `NotoSansJP-Regular.otf`
  likewise, while every `glyf` source — a variable source, and an
  OTTO-flavoured one, included — byte-matches. `ByteOps#convert_options?` now
  keys the `type1` target on the source's outline family (`CFF `/`CFF2` in its
  table directory), which reopens when the engine's width extraction matches.

### Changed

- `FONTISAN_ENGINE=auto` (the default) resolves the tiers in the order
  `native`, `ffi`, `ruby` (`Engine::AUTO_ORDER`; the #160 phase-3 gates
  passed): the native tier serves wherever the gem bundles the extension,
  FFI is next, and Ruby is the floor. `FONTISAN_ENGINE=native` or `ffi`
  still select the Rust tiers explicitly. Engine: fontisan-rs at git rev
  `386cf7cd473720c0fd5a0eebebfc0721a4b50c09` (crate version 0.1.0, published
  on crates.io on 2026-12-21), bundled as the magnus extension and the C-ABI
  shared library.
  Platform gems: `x86_64-linux`, `x86_64-linux-musl`, `arm64-darwin`,
  `x86_64-darwin`, `x64-mingw-ucrt`; the `java` gem carries the shared library
  for JRuby. Measured native factors per platform are in `BENCHMARKS.md`.

### Removed

- Audit/UCD documentation residue from the v0.3.0 audit/UCD subsystem
  removal: deleted `docs/cli/audit.md`, dropped the "🔍 Font Audit"
  feature card and "Font Audit" sidebar group, removed audit entries
  from `docs/cli/index.md`. No behavior change.
- CLDR subsystem (`Fontisan::Cldr`, `Models::Cldr::LanguageCoverage`,
  `lib/fontisan/config/cldr.yml`) and the `fontisan cldr` CLI
  subcommand. CLDR was added in TODO 21 as infrastructure for
  `fontisan audit`'s per-language coverage extractor; with the audit
  subsystem moved to ucode (v0.3.0), CLDR had no remaining consumer
  in fontisan. Not released in a published gem version.

### Added

- `.otc` input coverage for the engine tiers (#192 gap 7): a committed
  `spec/fixtures/local/TestOTC.otc` (the Ruby tier's own `ttc` to `otc`
  conversion of the fonttools TTC, with a spec that regenerates it so it cannot
  drift), `spec/fontisan/otc_input_spec.rb` over every read-side surface on
  both tiers, and `spec/corpus/otc_input_parity_spec.rb` in every parity cell.
- `spec/corpus/type1_target_parity_spec.rb` in every parity cell: every
  committed `format:type1` golden reproduced byte for byte, served by the tier
  for a `glyf` source and by Ruby for a CFF source.
- `native_byte_ops_spec` pins why a WOFF encode stays with Ruby: the routed
  bytes are the Ruby tier's, and the engine's own encode decodes to the same
  tables in a different stream.
- `Stitcher` explicit subfont declaration model: every `include_*`
  method accepts an `into:` keyword that names the target subfont.
  The user controls collection structure upfront rather than relying
  on after-the-fact splitting. Backward-compatible: without `into:`,
  bindings route to `:default` (single-font behavior unchanged).
- `Stitcher#write_collection(path, format:)` — writes all declared
  subfonts as a TTC/OTC with table sharing via the existing
  `Collection::Builder`. Each subfont compiled to TTF/OTF/CFF2 per
  the `format:` argument. Collection format auto-selected: `:ttf` →
  TTC, `:otf`/`:otf2` → OTC.
- `Stitcher#subfonts` — hash of name → bindings for inspection.
- `Stitcher#subfont_names` — declared subfont names in order.
- `Stitcher#write_to(path, format:, subfont:)` — writes a specific
  named subfont as a single file (default: `:default`).

### Architecture note

The previous design planned an after-the-fact "Splitter" that would
break bindings into plane-based groups at write time. This was
replaced with **explicit subfont declaration**: the user decides
which codepoints go into which subfont, and the Stitcher serializes
that declared structure. This is model-driven (the subfont
assignment IS the model) and editorially honest (collection
structure is an editorial decision, not an algorithmic one).

### Added

- `Fontisan::Tables::Cff2::Header` — CFF2 5-byte header builder
  (majorVersion=2, minorVersion=0, headerSize=5, topDictSize).
- `Fontisan::Tables::Cff2::IndexBuilder` — CFF2 INDEX builder with
  uint32 count (vs card16 in CFF1). Supports > 65,535 entries in the
  INDEX structure itself.
- `Fontisan::Tables::Cff2::DictEncoder` — encodes CFF DICT operands
  (integers + BCD reals) and operators (1-byte and 2-byte escape).
- `Fontisan::Ufo::Compile::Cff2` — from-scratch CFF2 table builder
  for UFO glyphs. Produces: Header + Top DICT (CharStrings + FontDICT
  offsets) + Global Subr INDEX + CharStrings INDEX + FontDICT INDEX
  (wrapping one FontDICT with empty PrivateDICT reference).
- `Fontisan::Ufo::Compile::Otf2Compiler` — compiles UFO → OTF with
  CFF2 outlines (table tag `CFF2` instead of `CFF `). Same OTTO sfnt
  signature as CFF1.
- `Stitcher#write_to` now accepts `format: :otf2` for CFF2 output.
- `GlyphLimit` recognizes `:otf2` format.

### Note on glyph cap

CFF2 does **not** bypass the 65,535 glyph cap. Per the OpenType spec,
the CFF2 CharStrings INDEX count must match `maxp.numGlyphs`, which is
uint16 in all font versions. For > 65,535 glyphs, TTC (TrueType
Collection) splitting is required. CFF2's value lies in variable font
support (`blend`/`vsindex` operators + VariationStore), CID-keyed
fonts (FDSelect), and improved subroutinization — not glyph count.

### Added

- `Fontisan::Stitcher::GlyphSignature` — deterministic SHA-256 signature
  of a glyph's outline identity (advance width + contours + components).
  Used to detect visually identical glyphs from different donors.
- `Fontisan::Stitcher::Deduplicator` — registry mapping signatures to
  canonical glyph names, enabling signature-based deduplication during
  Stitcher assembly. Merges identical outlines from different donors
  into a single gid, reducing the glyph count.
- `Fontisan::Stitcher::GlyphLimit` — format-specific glyph-count caps
  (TTF: 65,535; OTF: unlimited) and enforcement via `check!`.
- `Fontisan::GlyphLimitExceededError` — raised when the Stitcher's
  output exceeds the format's glyph cap, with actionable guidance
  (switch to OTF, reduce donors, split into TTC).
- `Stitcher.new(deduplicate: true)` — signature-based dedup is now the
  default; pass `deduplicate: false` to disable.

### Fixed

- Stitcher no longer silently produces an invalid TTF (or OTF) when
  the glyph count exceeds 65,535. Both TTF and OTF (CFF1) cap at
  65,535 glyphs because `maxp.num_glyphs` is uint16 and the CFF1
  CharStrings INDEX count is card16. The cap is now enforced BEFORE
  writing, and signature-based deduplication merges identical outlines
  to reduce the count. When dedup alone isn't enough,
  `GlyphLimitExceededError` is raised with actionable options
  (split into TTC, reduce donors, wait for CFF2) instead of the
  previous behavior (silent truncation + dropped cmap entries at
  the repair pass).

### Added (previous)

- `Fontisan::SvgToGlyf` — converts SVG path data (from ucode code-chart
  extraction) into `Ufo::Glyph` objects that feed directly into the
  existing Stitcher + TtfCompiler pipeline. The converter handles SVG
  path commands (M/L/H/V/C/S/Q/T/Z), relative and absolute coordinates,
  smooth-curve reflection, SVG `<g transform>` accumulation, viewBox
  coordinate normalization, and Y-axis flipping. Cubic-to-quadratic
  conversion and contour winding correction are handled automatically
  by the existing `Ufo::Compile::Filters` when compiling to TTF.
- `Fontisan::SvgToGlyf::Geometry::AffineTransform` — 2×3 matrix with
  compose/apply, used uniformly for all coordinate operations.
- `Fontisan::SvgToGlyf::Geometry::TransformParser` — parses SVG
  `transform="..."` attribute (translate, scale, rotate, matrix, skew).
- `Fontisan::SvgToGlyf::Geometry::Normalizer` — composes the viewBox →
  font UPM normalization (Y-flip + scale) with group transforms.
- `Fontisan::SvgToGlyf::Path::Parser` — tokenizes and parses SVG path
  `d` strings into typed Command objects with implicit-repetition support.
- `Fontisan::SvgToGlyf::Path::ContourBuilder` — converts commands to
  `Ufo::Contour` objects, tracking current-point, subpath-start, and
  control-point state for smooth-curve reflection.
- `Fontisan::SvgToGlyf::Document` — walks SVG XML (via Nokogiri),
  accumulating ancestor `<g>` transforms per `<path>`.
- `Fontisan::Ufo::Compile::Avar` — builds the OpenType `avar` (Axis
  Variation) table with per-axis non-linear maps (defaults to identity
  -1/0/1 mapping).
- `Fontisan::Ufo::Compile::Hvar` — builds the OpenType `HVAR`
  (Horizontal Metrics Variation) table with advance-width deltas per
  glyph.
- `Fontisan::Ufo::Compile::Mvar` — builds the OpenType `MVAR`
  (Metrics Variation) table for font-wide metric deltas (ascender,
  descender, etc.).
- `Fontisan::Ufo::Compile::Stat` — builds the OpenType `STAT` (Style
  Attributes) table with design axes, axis value tables, and elided
  fallback name ID.
- `Fontisan::Ufo::Compile::ItemVariationStore` — shared builder for
  the ItemVariationStore structure used by HVAR and MVAR
  (VariationRegionList + ItemVariationData with int8/int16 delta
  packing).
- `Fontisan::Ufo::Compile::VariableTtf` — orchestrator that compiles
  a default UFO master plus variation masters into a single variable
  TTF (emits fvar, gvar, HVAR, MVAR, avar, STAT alongside the standard
  TTF tables).
- `TtfCompiler#build_tables` — extracted public method returning the
  TTF table hash without writing, so `VariableTtf` can reuse the
  standard table pipeline.

### Fixed

- `Stitcher` silently dropped compound (composite) TrueType glyphs
  from TTF donors. The O(1) extraction path only handled `simple?`
  glyphs and returned `nil` for compounds. Compound glyphs are now
  recursively flattened (with affine transforms applied) into simple
  contours, making them self-contained. Affected donors include
  NotoSansCuneiform (U+12399), NotoSansTaiTham (594 glyphs),
  NotoSerifDivesAkuru (414), NotoSerifTaiYo (1007), and others.

### Removed

- Audit subsystem (`Fontisan::Audit`, `Fontisan::Commands::Audit*`,
  `Formatters::AuditTextRenderer` / `AuditDiffTextRenderer` /
  `LibrarySummaryTextRenderer`, `Models::Audit::*`) — moved to ucode.
  Never had external consumers.
- UCD/UCDXML subsystem (`Fontisan::Ucd`, `config/ucd.yml`) — moved to
  ucode. Never released in a published gem version.
- `fontisan audit` and `fontisan ucd` CLI subcommands.

### Added (documentation)
- Comprehensive documentation for WOFF/WOFF2 format support
- Color fonts documentation (COLR/CPAL, sbix, SVG tables)
- Font validation framework documentation
- Apple legacy font formats documentation ('true' signature, dfont)
- Font collection validation documentation
- Updated font hinting documentation
- Enhanced README with all v0.2.1-v0.2.7 features

### Changed (documentation)
- Improved documentation organization with dedicated feature guides
- Added more examples for command-line and Ruby API usage

## [0.2.7] - 2026-01-06

### Added
- Collection validation support with per-font reporting
- CollectionValidationReport model with overall status
- FontReport model for individual font validation results
- ValidateCommand.validate_collection method

### Fixed
- Windows compatibility for collection extraction
- Various test fixes unrelated to collection validation

## [0.2.6] - 2026-01-05

### Added
- Apple dfont collection support
- DfontParser for reading dfont format
- DfontBuilder for writing dfont format
- Proper handling of dfont as collection in info command

### Fixed
- Spec refactor for rubocop compliance
- Re-enabled previously skipped specs

## [0.2.5] - 2026-01-03

### Added
- Font validation framework
- Validator DSL for defining validation checks
- Predefined validation profiles (indexability, usability, production, web, spec_compliance)
- ValidationReport model with structured results
- 56 validation helper methods across 8 OpenType tables
- ValidateCommand with comprehensive CLI options

### Changed
- Improved lazy loading performance
- Removed page size alignment (was causing performance issues)

## [0.2.4] - 2026-01-03

### Fixed
- Subroutine-related issues
- Spec fixes
- Glyph builder fixes
- Test font fixtures for validation testing

### Added
- Color fonts support (COLR/CPAL tables)
- WOFF/WOFF2 conversion support
- WOFF/WOFF2 info command support
- WOFF2 validation support
- ColorGlyph, ColorLayer, ColorPalette models
- BitmapGlyph, BitmapStrike models
- SvgGlyph model
- CBLC, CBDT, COLR, CPAL, sbix, SVG table support

## [0.2.3] - 2025-12-30

### Added
- WOFF/WOFF2 font version display
- WOFF2 validation checks
- Proper TTC/OTC content info handling
- Collection info displays all fonts with metadata

## [0.2.2] - 2025-12-30

### Added
- Brief mode for font info command (`--brief` flag)
- 5x faster font indexing using metadata loading mode
- Only 13 essential attributes in brief mode
- Support for 5x performance improvement in batch processing

### Changed
- README refactor for better organization

## [0.2.1] - 2025-12-28

### Added
- Proper font hinting implementation
- Bidirectional TrueType <-> PostScript hint conversion
- HintValidator for validating converted hints
- TrueTypeInstructionAnalyzer for analyzing instructions
- TrueTypeInstructionGenerator for generating instructions
- Hint round-trip validation
- CFF2 variable font support for PostScript hints

## [0.2.0] - 2025-12-17

### Added
- Initial release of Fontisan
- Basic font conversion capabilities
- Font information display
- TTC/OTC collection support
- Basic validation framework
