# Reference facade (`Fontisan::Reference`)

Every golden is generated through this module; every engine tier serves the
same operations. Operations take a file path, never a loaded font. Read-type
results are typed value objects (`Fontisan::Reference::ReadFace`, `AuditReport`,
`ScanRow`, `AuditDirRow`, `OutlineHashes`, `ConvertResult`) whose accessors
read the canonical JSON-ready data (`data`): Hash with String keys sorted
bytewise, Array, String, Integer, true, false, nil. No Float (Fixed 16.16
values are raw integers) and no clock value. `Reference.canonical_json(data)` =
`JSON.pretty_generate` of the normalised data plus a trailing newline.

Errors: the wrapped class's exception propagates unchanged (`Errno::ENOENT`,
`Fontisan::InvalidFontError`, `Fontisan::Error` "Conversion failed: ...",
`ArgumentError`). `scan` and `audit_dir` never raise for a bad font; the failure
is recorded in the row/entry. A non-path argument raises `TypeError`.

## Operations

| Op | Returns |
|---|---|
| `read(path, mode: :metadata, lazy: true)` | Array of `ReadFace` (`index`, `format`, `tables`, `names`, `cmap`, `fvar`, `outlines`, `hmtx_metrics`, `post`, `layout`, `variation`, …) |
| `metadata(path)` | Array of `MetadataFace` (`index`, `format`, `family_name`, `subfamily_name`, `full_name`, `postscript_name`, `weight_class`, `width_class`, `italic`, `bold`, `units_per_em`, `glyph_count`, …); metadata-only, no digests |
| `tables(path)` | Array of `TableListFace` (`index`, `format`, `tables`: `TableInfo` `tag`, `length`); table-directory decode only, no table bodies or digests (lightweight WOFF/WOFF2 inspect) |
| `outline_hashes(path, index: 0)` | `OutlineHashes` (`kind`, `hashes`) |
| `audit(path, validate: false)` | Array of `AuditReport`, one per face (`font_index`, `family_name`, `validation_issues`, `validation_summary`, …) |
| `audit_dir(dir, validate: false)` | Array of `AuditDirRow` (`path`, `faces`, `error`), sorted by relative path; files with ttf otf ttc otc woff woff2 dfont pfa pfb extensions |
| `scan(paths)` | Array of `ScanRow` (`path`, `names`, `validation`, `errors`, …); `Fontisan.scan` delegates here |
| `convert(path, to:, output:, timestamp: nil)` | `ConvertResult` (`success?`, `input_path`, `output_path`, `source_format`, `target_format`, `input_size`, `output_size`, `variation_strategy` / `num_fonts`); runs quietly; `timestamp` is passed only when `to` is `woff2` |
| `extract(path, index:, output_dir:)` | path of the extracted file (`UnpackCommand`) |
| `instance(path, coords:, timestamp: nil)` | binary String (`Instancer#instance`); `timestamp` ignored |
| `glyph_ids(path, unicodes:, text:)` | sorted unique gids; raises `Fontisan::Error` "None of the requested characters exist in &lt;basename&gt;" |
| `subset(path, unicodes:, text:, profile: "web", timestamp: nil, layout_subset: true)` | binary String; gids then `Subset::Builder`; layout-aware for web unless `layout_subset: false`; `timestamp` ignored |
| `facts(path)` | Array of `FaceFacts` (one per face): `index`, `format`, `names`, `traits`, `kind`, `group`, `line_metrics`, `vertical`, `features`, `variable`, `axes`, `named_instance_count`, `coverage` |
| `instance_postscript_name(path, coords: {}, index: 0)` | String: the Adobe TN #5902 PostScript name for the instance at `coords` (axis tag => user value), or nil for a static face |

`Engine.scan` and `Engine.audit_dir` return the same `ScanRow` / `AuditDirRow`
objects with `served_by` set.

Three additions to existing behaviour, nothing else: optional `timestamp:`
(Unix seconds or Time) fixing `head.modified` in WOFF2 encode and
`StaticFontBuilder` (nil = today's clock behaviour); fontist's `glyph_ids` step
in `subset`; quiet `convert`.

## `tables` face

`index, format, tables` where each table is `tag` and `length` (uncompressed
length for WOFF/WOFF2 directory entries, SFNT table length for TrueType/OpenType).
Only the table directory is decoded; table bodies and digests are not read.

## `metadata` face

`index, format, family_name, subfamily_name, full_name, postscript_name,
typographic_family_name, typographic_subfamily_name, wws_family_name,
wws_subfamily_name, weight_class, width_class, italic, bold, units_per_em,
glyph_count`. It loads only the metadata tables (no file/table digests) and is
the cataloging/indexing counterpart to the full `read` snapshot.

## `read` face

`index, format, mode, lazy, file_sha256`, `tables` (`tag, length, sha256, error`
per table; sha256 nil when the loading mode gates the table out, `error` is the
exception class when loading/parsing failed), `names` (`platform_id, encoding_id,
language_id, name_id, string` decoded as fontist's `decode_name_record_manually`),
`header_fields` (`head`, `hhea`, `maxp`, `OS/2`: every field of the parsed record
with Ruby's field names; Strings that are printable ASCII stay text, others are
`"0x"+hex`), `cmap` (`count`, `sha256`, `subtable_formats`; sha256 is SHA-256 over
the sorted codepoints as big-endian uint32), `fvar` (`axes` with `*_raw` Fixed
integers, `instances` with `coordinates_raw`), `outlines` (`kind`, `count`,
`digest` = SHA-256 over the concatenated 32-byte per-glyph hashes).

Per-glyph outline hash: glyf fonts hash the glyph's byte range of `glyf`, located
via the parsed `loca` (empty glyph = hash of the empty string); CFF fonts hash the
CharString bytes of the CharStrings INDEX entry; CFF2 fonts (`kind` "cff2")
hash the CharStrings INDEX entries located through Top DICT operator 17 (the
INDEX count is a uint32).

Further `read` face fields (all nil when the table is absent or gated out):

- `post`: `version_raw, italic_angle_raw, underline_position,
  underline_thickness, is_fixed_pitch, min_mem_type42, max_mem_type42,
  min_mem_type1, max_mem_type1`, `glyph_name_count` and `glyph_names_sha256`
  (SHA-256 of the glyph names joined with "\n"), or `glyph_names_error`.
- `hmtx_metrics`: `count` (glyphs) and `sha256` over the decoded `Hmtx#metric_for`
  result of every glyph (advance as uint32 BE, lsb as int32 BE, concatenated), or
  `{error}`. A decoded-value digest: the `tables` digests are raw bytes and no
  convert golden reads hmtx. (Parsed glyf coordinates are covered by the convert
  goldens, whose ttf -> otf rebuild decodes every simple glyph; measured red under
  a coordinate-delta mutation.)
- `layout`: `GSUB` / `GPOS` => `{scripts, features}` where `features` maps each
  script tag to its feature tags, exactly as the table classes report them
  (they answer `[]` when parsing fails; that is the reference behaviour).
- `variation`: `gvar`, `HVAR`, `VVAR`, `MVAR`, `STAT` parsed digests, below;
  `{"error"=>class}` when the table cannot be read.

## Parsed table digests (`variation`)

Computed from the raw table bytes by `Fontisan::Reference::TableDigests`. A
"parts digest" is SHA-256 over the concatenated 32-byte SHA-256 of each part.

- `gvar`: `version, axis_count, flags, glyph_count, glyphs_with_data,
  shared_tuple_count, shared_tuples_sha256` (the `shared_tuple_count x
  axis_count x 2` bytes at `sharedTuplesOffset`), `glyphs_digest` = parts
  digest over each glyph's GlyphVariationData byte range (offset array
  `u16*2` or `u32` by flag bit 0, relative to `glyphVariationDataArrayOffset`).
- `item_variation_store` (HVAR, VVAR, MVAR): `region_count, item_data_count,
  regions_sha256` (4 + regionCount x axisCount x 6 bytes), `data_sha256` (one
  per ItemVariationData: 6 + 2 x regionIndexCount + itemCount x row bytes; row
  = wordCount + regionIndexCount, or 4 x wordCount + 2 x (regionIndexCount -
  wordCount) with the long-words flag), `data_digest` = parts digest of those.
- `HVAR`/`VVAR`: `version`, `item_variation_store`, and `advance_mapping`,
  `lsb_mapping`, `rsb_mapping` (nil when the offset is 0) each
  `{format, entry_format, map_count, sha256}` over the whole DeltaSetIndexMap
  (4 or 6 byte header + mapCount x entrySize).
- `MVAR`: `version`, `value_records` (`tag, outer, inner`), `item_variation_store`
  (Offset16 from the table start, per the OpenType spec).
- `STAT`: `version, elided_fallback_name_id` (nil before 1.1), `axes` (`tag,
  name_id, ordering`), `axis_values` in table order: formats 1-3 as
  `format, axis_index, flags, value_name_id` plus `value_raw` /
  `nominal_raw, range_min_raw, range_max_raw` / `value_raw, linked_value_raw`
  (Fixed 16.16 integers); format 4 with `axis_values` (`axis_index, value`).

## `facts` face

Per-face font facts, mirroring the fontisan-rs `face_facts` document (C ABI
`OP_FACE_FACTS`, op code 17) and DesignCraft `crates/fonts`:

- `index` (face index within the file), `format` (file format: `ttf`, `otf`,
  `ttc`, `woff`, ...).
- `names` (null when the font has no readable family name): `family`
  (typographic ID 16 else legacy ID 1), `style` (typographic ID 17 else legacy
  ID 2, `"Regular"` when absent), `legacy_family` (ID 1), `legacy_style` (ID 2),
  `legacy_family_split` (ID 1 and ID 16 disagree in a language they share),
  `wws` (`[family, style]` from IDs 21/22 when they differ from
  `family`/`style`, else null), `family_aliases` (localized IDs 16 and 1, sorted
  unique), `style_aliases` (localized IDs 17 and 2; only 17 on a legacy family
  split), `full_name` (ID 4, English or first), `postscript_name` (ID 6,
  English or first). English-or-first ranking and strings follow the Rust
  engine's read-fonts/skrifa rules.
- `traits`: `weight` (OS/2 `usWeightClass`, else 700 from head.macStyle bold,
  else the style name's implied weight) and `italic` (OS/2 fsSelection
  ITALIC/OBLIQUE, head.macStyle italic, post italic angle, or the style name).
- `kind`: `format` (`truetype` / `opentype` / `variable` / `color`; colour
  tables win over `fvar`, which wins over CFF/CFF2, else TrueType), `class`
  (`serif` / `slab_serif` / `sans_serif` / `script` / `monospaced` /
  `decorative` / `symbol` / `other`) and `panose` (10 OS/2 PANOSE bytes, all
  zero when absent). Classification comes from PANOSE, then the OS/2 IBM
  family class, then the family name, then the `l`/`I` outline's serifs.
- `group`: `group` (`western` / `japanese` / `chinese_simplified` /
  `chinese_traditional` / `korean`) and `native` (the CJK family name in the
  group's language when it differs from the English family, else null). The
  group comes from the `meta` `dlng`/`slng` tags, the name table's languages,
  the OS/2 code pages (a pan-CJK family's region tag in its family name breaks
  ties), then character coverage.
- `line_metrics` (null without a readable `head` table): `units_per_em`,
  `ascent`, `descent`, `leading` (OS/2 typo metrics when `USE_TYPO_METRICS` is
  set, else hhea, else OS/2 typo/win); `typo_ascent` (OS/2 `sTypoAscender` when
  plausible, else `ascent`); `cap_height` and `x_height` (OS/2 values when
  plausible, else measured from `H`/`I`/`E`/`T` and `x`/`z`/`v` outlines, else
  0.72 and 0.5 of `ascent`).
- `vertical`: `em_box` (`[top, bottom]` font units, y up), `em_box_source`
  (`ideographic` / `cap_height` / `assumed`), `declared_em_box` (null for the
  assumed fallback), `ideographic_em_box` (null when not the font's own), and
  `icf_box` (the ideographic character face box). The em box is `BASE`
  `idtp`/`ideo` (Han script, then Kana, then `DFLT`, then first script), else a
  CJK font's one-em OS/2 typo ascender/descender, else centred on the cap
  height, else 0.88 em above the baseline; the ICF box is `BASE` `icft`/`icfb`
  (one alone mirrored inside the em box), else the em box inset by 5%.
- `features`: `tags` (sorted union of the GSUB and GPOS FeatureList tags) and
  `stylistic_sets` (`{"1": name, ...}` for `ss01`..`ss20` whose FeatureParams
  uiNameID resolves to a non-empty name-table string).
- `variable` (the font has an `fvar` table), `axes` (for a variable face: each
  `{tag, min_raw, default_raw, max_raw, name_id}` with the 16.16 Fixed user
  values as raw integers; the Rust FFI JSON renders these as user-unit floats
  `min`/`default`/`max`), `named_instance_count`.
- `coverage`: `codepoints`, the number of mapped, non-`.notdef` codepoints
  from the best Unicode cmap subtable (format 12 preferred over format 4), and
  `ranges`, sorted inclusive `[start, end]` codepoint ranges with adjacent
  codepoints merged. At most 8,192 ranges are emitted; when a face has more,
  `ranges_truncated` is `true` (absent otherwise).

Font-unit metric values (`line_metrics`, `em_box`, `declared_em_box`,
`ideographic_em_box`, `icf_box`) are integers, rounded half away from zero
when the computed value is fractional (e.g. a cap-height centred em box). The
Rust FFI/JSON face-facts document carries the same values as `f64`; a tier
serving the canonical Ruby document rounds them the same way. Object keys are
sorted bytewise as everywhere in the canonical form.

`Fontisan::Face` exposes the same facts for a loaded font:
`Face.names`, `Face.traits`, `Face.kind`, `Face.panose_distance`, `Face.group`,
`Face.line_metrics`, `Face.em_box` / `em_box_with_source` / `declared_em_box` /
`ideographic_em_box` / `icf_box`, `Face.v_advance(gid)` / `v_origin(gid)`,
`Face.features`, `Face.instance_postscript_name(font, coords)`,
`Face.covers?` / `glyph_for` / `chars` / `char_for_glyph` /
`codepoint_count` / `coverage_ranges`, and
`Face.shape_table_info(font, table:)` (the `ShapeTableInfo` script, language
system, features and lookups of the GSUB/GPOS shaper).

## `instance_postscript_name`

The Adobe TN #5902 PostScript name of a variable font's instance at `coords`
(`{axis_tag => user_value}`; absent axes use their defaults). A named instance's
own `postScriptNameID` wins (characters a PostScript name cannot hold dropped,
at most 63 characters); otherwise the family prefix (name ID 25, else ID 16,
else ID 1, ASCII letters and digits only) joined to the instance subfamily by a
hyphen (shortened with a digest when past 63 characters). A point no named
instance covers is named by its axis values (`AndreVar_900wght_5.5wdth`). The
default point gets the file's `name` ID 6; a static face returns nil. The C ABI
equivalent is `OP_INSTANCE_PSNAME` (op code 18).

## Audit canonical form

`AuditCommand` with `include_codepoints: false`; `generated_at` and
`fontisan_version` dropped; Float fields become raw Fixed integers:
`font_revision` -> `font_revision_raw`, axis `min_value/default_value/max_value`
-> `*_raw` (value x 65536, rounded).

Object addresses in messages (`#<Class:0x000...>`, from checks that crash) become
`#<Class>`, so the text is stable between runs.

## Scan row (one per face)

`path, collection_index (nil for non-collections), sha256, format, is_collection,
num_faces, has_fvar`, `names` and `english_names` (`family_name, full_name,
subfamily_name, preferred_family, preferred_subfamily, postscript_name`;
`names` uses fontist's any-platform fallback as `FontFile`, `english_names` is
`english_name` only as `CollectionFile`; `english_names` is nil for
non-collections), `variable_instances` (`family, style, full_name`, fontist's
RIBBI rule, from a second full-mode load), `validation` (`profile, valid,
status, issues[severity, category, message, location], error_summary` = fontist's
`"category: message; ..."`), and `errors`:

- `font_file`: what `FontFile.extract_font_info_from_path` would raise (only
  rows of the face it reads: non-collection or index 0), as `{class, message,
  cause}`; message `"Font file could not be parsed: #&lt;Class: msg&gt;."`.
- `collection_file`: what `CollectionFile.from_path` would raise for the file
  (same on every row of the file): "Font collection could not be loaded: ..."
  (for a non-collection the text is "...: File is not a recognized font collection
  (TTC/OTC/dfont)", because `CollectionFile` wraps its own raise; a collection with
  no faces gets one row of its own, `num_faces` 0, to carry the error) or "Font collection failed indexability validation (first font): ...".
- `collection_member`: error of the lazy:false metadata load that
  `CollectionFile#[]` performs for this face, `{class, message}`.
