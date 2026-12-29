# Benchmarks

Reference corpus `ci` tier benches for the #157 operations (`rake bench`).

- fontisan SHA: `6806181894f8dd9d4fa4cba3ea3cf3ffef59d341`
- Ruby: 3.4.8 (arm64-darwin25)
- Runner: darwin25, Apple M2, 8 cores
- Rounds: 5 (median per op); each op is the fastest of repeated calls (at least 3 calls or 0.25 s of measured time)

| operation | median |
|---|---|
| table_parse | 5.9 ms |
| names | 5.0 ms |
| cmap_coverage | 2.7 ms |
| audit_file | 368.2 ms |
| audit_dir | 496.3 ms |
| scan_dir | 265.6 ms |
| vf_instance | 141.6 ms |
| woff2_decode | 93.5 ms |
| convert_roundtrip | 109.2 ms |
| woff2_encode | 994.6 ms |
| scan_peak_rss (directory scan) | 60.4 MB |

## Engine tier factors

- Ruby: 3.4.8 (arm64-darwin25); local macOS arm64 (Apple M2), not CI
- fontisan SHA: `d8e13aae38212cb0507cee03d6ce8fbbf53061e2`

Median of 5+ interleaved rounds, one engine per run (`FONTISAN_ENGINE`, strict). Factor = ruby time / tier time (above 1.00x is faster than Ruby; RSS rows show tier / ruby). Hard floor: native and ffi factors on audit_file, audit_dir, scan_dir must be at least 1.00x and their peak RSS must not exceed ruby's by more than 3%. Other columns are reported, not gated.

| metric | ruby | native | ffi | native factor | ffi factor | status |
|---|---|---|---|---|---|---|
| audit_file | 371.9 ms | 12.3 ms | 12.3 ms | 30.26x | 30.13x | ok |
| audit_dir | 481.6 ms | 58.6 ms | 58.2 ms | 8.22x | 8.27x | ok: gated |
| scan_dir | 239.0 ms | 60.7 ms | 58.2 ms | 3.94x | 4.11x | ok: gated |
| scan_peak_rss_kb | 58.5 MB | 56.3 MB | 57.5 MB | 0.96x | 0.98x | ok: gated |

**RESULT: PASS**

The table above is the local macOS arm64 measurement. CI measures the other platforms (`perf-gate.yml`, job `tiers`; one `perf-tiers-<platform>` artifact each); their rows are added when those runs are green.

## Published factors per platform (CI)

Native factor (ruby time / native time) from the `perf-gate.yml` `tiers` jobs, run 42807490330 on fontisan `5e1bd0fc0b3f2373ca6d53d7360e28d4497bbfe2`. Median of 5+ interleaved rounds, one engine per run, hard floor 1.00x on audit_file, audit_dir and scan_dir and native peak RSS at or below ruby's. Every cell below passed the floor.

| platform (runner) | audit_file | audit_dir | scan_dir | scan peak RSS (native / ruby) |
|---|---|---|---|---|
| x86_64-linux (ubuntu-22.04) | 44.80x | 21.32x | 15.39x | 0.86x |
| x86_64-linux-musl (alpine) | 25.91x | 14.67x | 11.27x | 0.89x |
| aarch64-linux (ubuntu-22.04-arm) | 46.80x | 11.32x | 8.27x | 0.88x |
| x86_64-darwin (macos-15-intel) | 39.82x | 10.25x | 9.51x | 0.94x |
| x64-mingw-ucrt (windows-2025) | 30.32x | 17.12x | 10.89x | 0.85x |
| arm64-darwin (macos-15) | 40.39x | 6.81x | 5.51x | 0.91x |

All six rows now come from CI. arm64-darwin has no committed baseline yet, so it is checked against the 1.00x floor only. The lowest published native factor on a gated operation is 5.51x (scan_dir, arm64-darwin).


## Compile pipeline (TODO.remaining/20)

- Ruby: 4.0.7 (arm64-darwin23); local macOS arm64, single runs (runner
  noise +-20%; rerun the scripts rather than comparing one line)
- Scripts: `benchmark/compile_benchmark.rb` (also `--large` for 65k),
  `benchmark/collection_benchmark.rb`, `benchmark/fonttools_compare.rb`

fontisan in-memory compiler (synthetic 1-contour glyphs, 1 UPM):

| op | 1k glyphs | 10k glyphs |
|---|---|---|
| TTF compile | ~30-40 ms (25-31k glyphs/s) | ~190 ms (~50k glyphs/s) |
| OTF compile | ~25-30 ms (34-40k glyphs/s) | ~178 ms (~56k glyphs/s) |
| CFF2 OTF compile | ~24 ms (41k glyphs/s) | ~183 ms (~55k glyphs/s) |

Collection assembly (dedup pack, after compiling N x 1000-glyph faces):
4 faces ~17 ms (output 74% smaller than the raw faces), 8 faces ~10 ms
(86% smaller).

fontisan vs ufo2ft (fontTools), same on-disk synthetic UFO, full
read+compile pipeline, 1000 glyphs (5-round medians for the #540
before/after columns; ufo2ft from single runs):

| op | fontisan before | fontisan after | ufo2ft | fontisan output vs ufo2ft |
|---|---|---|---|---|
| TTF | ~0.7-1.3 s | ~105-115 ms | ~0.7-1.0 s | 32,752 B vs 40,532 B (smaller) |
| OTF | ~0.75-2.9 s | ~105-195 ms | ~0.7-1.1 s | 23,752 B vs 13,616 B (larger) |

The disk-path UFO reader is no longer the bottleneck. `Ufo::Font.open`
for the 1,000-glyph UFO dropped from ~0.66-0.92 s to ~67-76 ms
(~0.07 ms/glyph, about 10x faster). `.glif` files are now scanned in
one pass (`Ufo::GlifParser`) instead of building an XML DOM and running
XPath per element; layers are also read once from their
`layercontents.plist` directory (a UFO 3 pair entry previously made the
reader parse every glyph twice). In-memory compilation is unchanged at
~30-40 ms, and generated font bytes are identical apart from `head`
timestamps and checksum adjustment.

## Head-to-head competitor matrix

Run with `bundle exec rake competitors` (`benchmark/competitor_matrix.rb`), or
dispatch `.github/workflows/competitor-matrix.yml`; the matrix is optional-tool
tolerant and reports `n/a` for any missing competitor. The checked-in numbers
are a 5-round median from CI run 52318966693 on the fetched `ci` corpus
(`source-sans-3-regular-ttf`, `source-sans-3-regular-otf`,
`source-sans-3-vf-upright-ttf`, `noto-sans-hinted-regular`, and the WOFF2 of
Source Sans 3 Regular), measured on x86_64-linux (GitHub Actions ubuntu-latest)
with Ruby 3.4.13, fontisan 0.4.68 (native auto tier), fontTools 4.55.8,
HarfBuzz `hb-subset` 12.3.2, and fontkit 3.1.1. Each tool times inside its
runtime, except HarfBuzz, whose `hb-subset` CLI timing includes process
startup. `parse_metadata` reads four fonts; `subset_text` subsets the TTF with a
fixed 54-byte ASCII text; `vf_instance` pins `wght=700`; `woff2_decode` decodes
the WOFF2 table directory; and `woff2_encode` converts the TTF to WOFF2.

| operation | fontisan | fontTools | HarfBuzz | fontkit | fastest |
|---|---:|---:|---:|---:|---|
| parse_metadata | 2.5 ms | 4.0 ms | n/a | 8.6 ms | fontisan |
| subset_text | 3.7 ms | 200.3 ms | 3.1 ms | 16.5 ms | harfbuzz |
| vf_instance | 6.8 ms | 5182.7 ms | 11.3 ms | n/a | fontisan |
| woff2_decode | 0.5 ms | 379.0 ms | n/a | 7.7 ms | fontisan |
| woff2_encode | 788.6 ms | 1257.7 ms | n/a | n/a | fontisan |

### Conformance

Every produced font artifact is parsed independently by fontTools
(`benchmark/competitors/validate_output.py`); metadata rows are compared to
the expected family/weight values for the four fonts.

| tool | metadata | subset_text | vf_instance | woff2_decode | woff2_encode |
|---|---|---|---|---|---|
| fontisan | PASS | PASS (66 glyphs, 17124 B) | PASS (fvar=false, weight=700, 2478 glyphs) | PASS | PASS (18 tables, 139196 B) |
| fonttools | PASS | PASS (66 glyphs, 17708 B) | PASS (fvar=false, weight=700, 2478 glyphs) | PASS | PASS (18 tables, 138852 B) |
| harfbuzz | n/a | PASS (66 glyphs, 17576 B) | PASS (fvar=false, weight=700, 1791 glyphs) | n/a | n/a |
| fontkit | PASS | PARTIAL (no standalone cmap; 42 glyphs, 11899 B) | n/a | PASS | n/a |

Notes on the comparison:

- `parse_metadata` now uses fontisan's lightweight `Reference.metadata` path
  (direct SFNT name/OS/2/head/maxp reads, no table digests) against the
  competitors' lazy opens.
- `woff2_decode` uses fontisan's `Reference.tables` table-directory decode
  (`Woff2Font.table_directory` reads the header/table directory without
  decompressing the Brotli table block); fontTools fully loads the WOFF2 and
  fontkit opens it lazily.
- fontisan's `subset_text` is layout-aware by default: GSUB/GPOS/GDEF are
  rewritten to the retained glyph set with glyph-ID/class remapping and empty
  lookups/features pruned, `post` is v3 and `name` keeps IDs 0-6. It keeps the
  same 66 glyphs as fontTools at 17,124 B (fontTools 17,708 B; HarfBuzz
  17,576 B) and passes the independent cmap/text-coverage check. The timing
  includes the layout work; fontkit's `createSubset` is a PDF-oriented subset
  without a standalone cmap, hence PARTIAL.
- HarfBuzz's VF instance keeps 1791 glyphs vs 2478 for fontTools/fontisan
  (HarfBuzz drops unused glyphs by default in `hb-subset`), yet still validates
  as a static `wght=700` font.
- HarfBuzz timing is CLI end-to-end (process spawn included); the in-process
  timings for fontisan, fontTools and fontkit do not include process spawn.
  Competitor installs and runner platforms vary; dispatch the workflow before
  citing another platform.

## Subset shaping and table-size baseline

Run with `bundle exec rake subset_shaping` (`benchmark/subset_shaping_check.rb`;
`STRICT=1` gates shaping and the artifact-size target). Baseline for the Source
Sans 3 ci-corpus request (`The quick brown fox jumps over the lazy dog
0123456789`, web profile, layout-aware default):

- Subset: **17,124 B** (target <= 25,000 B; fontTools default 17,415 B)
- `GPOS=3,132`, `GSUB=2,188`, `GDEF=44`, `post=32`, `name=494`, `glyf=10,144`,
  `loca=268`, `hmtx=264`, `cmap=116` (remaining metadata tables total 182 B)
- HarfBuzz shaping: **PASS** for kerning/ligature (`AVATAR To office fi fl The
  quick brown fox`, 41 positioned glyphs), mark attachment (`x́z̈ q̂`, 7
  positioned glyphs), and the Source Sans 3 VF default-instance fixture (47
  positioned glyphs).

The layout-aware subsetter rewrites GSUB/GPOS/GDEF to the retained glyph set,
prunes empty lookups/features, writes `post` v3 and keeps `name` IDs 0-6. The
old pass-through output is available with `layout_subset: false`.
