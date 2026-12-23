# Fontisan SOTA audit — improvements list

Review rounds: 6 of 6 (complete — written once, then re-audited and rewritten five
times).

Scope: implementation, design, website/docs across fontist/fontisan, fontist/fontisan-rs
and the sibling faces (fontisan-python, fontist-py, fontist-ts). Evidence: repo code at
main `5e64704`, GitHub issues, CI runs, docs build (`astro build`: 103 pages, 0 broken
internal/sidebar links).

## P0 — blocking SOTA parity / correctness

1. **Fontspector parity programme (#247)** — 188 open parity issues remain (9 closed of
   197): ~87 `googlefonts/*` checks, ~101 universal/opentype checks. The `fontspector`
   profile currently carries 41 checks; full parity needs Ruby checks + Rust
   `audit::fontspector::REGISTRY` + FFI/native tier + goldens per check.
2. **Large-tier read goldens are stale** — `corpus-large` fails on main for
   `corpus/goldens/read-large/noto-serif-cjk-ttc.json` and
   `noto-serif-cjk-vf-otc.json` (`committed "}" fresh "},"` at lines 2305/559). #452
   changed the default validation output (`validate: true` now runs basic model
   requirements too) and these two goldens were not regenerated. Reproduce:
   `TIER=large bundle exec rake corpus:verify`; fix: `TIER=large bundle exec rake corpus:regenerate`.
3. **Ruby 4.1 ABI builds — PR #454 open** (`ruby-41-native-builds`, worktree
   `/Users/mulgogi/src/parsanol/worktrees/fontisan-41`). It adds the rb-sys
   `abec4877` crates-io patch, the `stable-api-compiled-fallback` Cargo feature,
   gem-build 4.1 in `stable-ruby-versions`, `RUBY_CC_VERSION` + `tag:
   "docker-rake-compiler-dock-1.13"` on cross-gem, and a build-only dock Gemfile.
   `gem-build.yml` workflow_dispatch built all ten platform gems with
   `native/4.1/*.so`; the Ruby 4.1 smoke passed. Remaining on the PR: the `rake`
   Ruby 4.1 legs are blocked upstream (lutaml 0.12 publishes no Ruby 4.1 platform gem
   — source build fails, lutaml/lutaml#1803); the JRuby smoke is red from the
   upstream lutaml JRuby `Ractor` const bug (also red on main); the Windows 3.4 leg
   segfaulted in Ruby 3.4.13 parsing COLR (item 11). `release.yml` still pins host
   Ruby `3.4` and has no rc2 cross-build step — align it once #454 lands.
4. **`Variation::Subsetter` placeholder methods** — `subset_gvar_table`,
   `subset_cff2_table`, `subset_metrics_table`, `update_glyph_tables`, `subset_fvar_table`,
   axis/region methods only record pass-through notes (TODO.bug-fixes/03). Variable
   subsetting via the Variation API does not subset variation tables.
5. **Stitcher gid-cap data loss (`BUG-stitcher-gid-cap-65535.md`)** — the post-write
   repair drops cmap entries whose gid exceeds 65,534; needs a design decision (TTC
   split or an explicit error rather than silent repair), plus an update of the bug
   note. (The companion `BUG-stitcher-drops-isolated-cps.md` looks fixed: a regression
   spec exists in `spec/fontisan/stitcher/cmap_preservation_spec.rb`, but it loads a
   machine-local path (`/Users/mulgogi/src/essenfont/...`) and skips on CI — move the
   donor to the corpus/fixtures so CI guards it and update the BUG status.)

## P1 — design / consistency / platform

6. **Engine parity issue #192 is stale** — its listed gaps are now served: `glyph_ids`,
   `outline_hashes`, `convert` to svg, Type 1 reader/conversions, dfont, `.otc` hint
   (SVG font source is out of scope). Verify the capability matrix, update/close #192.
7. **CI/main health** — main: `corpus-large` red (item 2), `rake` red from a cancelled
   4.0 macOS runner, `gem-build` red in the JRuby smoke from upstream lutaml
   (`Ractor` unguarded on JRuby). PR #454: Windows 3.4 rake segfaulted in Ruby
   3.4.13 (item 11); 4.1 rake legs blocked upstream. JRuby FFI parity SIGILL (#214) is
   nondeterministic and `continue-on-error`. Python faces: fontist-py and fontisan-python
   have full wheel matrices but are **not on PyPI** (404); `@fontist/fontist` npm 1.1.0
   is published; fontisan-ts (#165) is missing entirely; #167 repo-split undecided;
   master #164 checklist is stale (delivered legs still unchecked).
8. **`PfbGenerator#weight` always returns "Regular"** — `lib/fontisan/type1/pfb_generator.rb:112`
   checks `os2.respond_to?(:weight_class)`, but `Tables::Os2` exposes only
   `us_weight_class` (`os2.rb:25`). This is the "respond_to? on a method that does not
   exist" bug class (TODO.bug-fixes/12): replace with `us_weight_class` and add a spec.
9. **COLRv1 not supported** — `Tables::Colr` parses v0 only; COLRv1 paint graphs remain
   TODO.remaining/10.
10. **CHANGELOG stale — fixed round 6.** Added Unreleased entries for unified
    validation (#452) and Ractor support (#453); the `Changed` entry's contradiction
    with `Engine::AUTO_ORDER` is corrected (`auto` = `native`, `ffi`, `ruby`; the
    nonexistent `NATIVE_PREFERRED_ORDER` reference removed); the engine rev is updated
    to the pinned `386cf7cd473720c0fd5a0eebebfc0721a4b50c09` (crate 0.1.0, published on
    crates.io 2026-12-21; the gem intentionally pins a newer rev, so the ext
    `Cargo.toml` "not on crates.io yet" comments were also corrected — move to a
    version pin on the next crate release).
11. **COLR parsing is O(n) BinData churn — 9.3s for TwemojiMozilla, and the Windows
    3.4.13 segfault path** — `Tables::Colr#parse_layer_records` builds a BinData
    `LayerRecord` (and `BaseGlyphRecord`) per 4-byte/6-byte record:
    TwemojiMozilla.ttf has 33,179 layer records + 3,689 base records and `table("COLR")`
    takes 9.3s (benchmark: one BinData record `.new` ≈ 170µs, `.read` ≈ 300µs). On PR
    #454 the Windows Ruby 3.4.13 rake leg died with `[BUG] Segmentation fault` at
    `bindata/struct.rb:196 define_singleton_method` inside
    `spec/integration/color_emoji_fonts_spec.rb:173` → `colr.rb:257` — the same
    per-record prototype-instantiation path (main's run passed the same spec, so it is
    intermittent). Fix: bulk-unpack the arrays (`data.unpack("n*")`) into lightweight
    value objects (drop BinData for the two inner record classes, keep `#read`/helper
    API) — milliseconds instead of seconds, and no 33k `define_singleton_method`
    calls. `Tables::Cpal#parse_color_records` has the same per-byte loop (smaller
    counts) and can use one `unpack("C*")`.
12. **`Ufo::Compile::Colr` writes 3-byte LayerRecords (spec says 4) and is never
    wired in** — `lib/fontisan/ufo/compile/colr.rb` packs each layer record as
    `pack("nC")` (uint16 glyph + uint8 palette) with `LAYER_RECORD_SIZE = 3`, but the
    OpenType COLR v0 LayerRecord is 4 bytes (uint16 glyphID + uint16 paletteIndex,
    0xFFFF = foreground). The spec only checks the 14-byte header, so it passes. The
    builder is autoloaded in `ufo/compile.rb` but no compiler calls it (nor `Cpal`,
    `SvgTable`, `Sbix`; only `CbdtCblc` is wired, `base_compiler.rb:88`). Fix the pack
    format/size, add a round-trip spec through `Tables::Colr.read`, and either wire
    the color builders into the compile pipeline or remove them from the autoload list.

## P2 — code quality / docs / website

13. **Ractor coverage is facade-focused** — `spec/fontisan/ractor_spec.rb` covers read,
    info, validate, Reference read/scan/audit/audit_dir/convert/subset/glyph_ids/
    outline_hashes and Engine isolation; add `extract`/`instance`, and a guard spec for
    new mutable constants/class-level caches. Code audit is otherwise clean: no class
    variables, no `define_method` Procs, no `require_relative`, no
    `instance_variable_get/set` in `lib/`.
14. **Design-rule tail** — `type1/pfb_generator.rb:112,145` and
    `converters/type1_converter.rb:604` use `respond_to?` on table models (see item 8);
    the other ~35 `respond_to?` uses are IO/timestamp protocol checks. `Fontisan.validate(path,
    profile:, options: {})` has an unused `options` keyword (`lib/fontisan.rb:307`).
15. **Docs/website** — refreshed and verified: unified validation guide (overview,
    profiles, requirements, custom), API validator pages, CLI validate pages, engines
    (Ractor section), README validation section + Engine note, docs/VALIDATION.adoc,
    docs/VARIABLE_FONT_OPERATIONS.adoc, docs/FEATURE_PARITY.adoc, homepage
    validation/CLI hero; counts verified against `Runner.profile_names` (19 profiles;
    31/10/34/42/26/42/41) and `Profile::REQUIREMENT_CLASS_MAP` (17 types). Round 4
    fixed stale pages (`docs/guide/validation.md`, `docs/VARIABLE_FONT_OPERATIONS.adoc`
    `VariableFontValidator`, `docs/FEATURE_PARITY.adoc` DSL naming) and the 13→17
    requirement-type count. Round 6 fixed: `docs/guide/engines.md` overclaimed Ruby
    4.1 in the published platform matrix (now Ruby 3.2 to 4.0, matching gem-build
    until #454 lands); site default meta descriptions and hero tagline now read "pure
    Ruby core with optional precompiled Rust tiers" instead of an unqualified "100%
    Pure Ruby". Remaining: `docs/TODO.improve-docs.md` is stale (VitePress sidebar
    refs, retired Validators; gitignored via `TODO.*`); `docs/index.md` is a legacy
    VitePress page excluded from the Astro build and still says "100% Pure Ruby";
    fontist.org/fontist.github.io untouched.
16. **Pending specs** — 280 pending in CI (fontTools not installed, nokogiri unavailable,
    fontconfig unavailable, …). Offline fixtures for those cases would raise signal
    (the Stitcher U+12399 regression spec is one example: it skips on CI).
17. **Validation profile/doc drift risk** — profile counts in docs must be updated when
    YAMLs change; no automated doc-count test. Consider a docs check in CI that reads
    `Validation::Runner.requirements_for(name).size`.
18. **Project instructions stale (`CLAUDE.md`) — fixed round 4** — it still said the
    DSL `lib/fontisan/validators/` framework was active and `lib/fontisan/validation/`
    was commented out, named `Validators::ProfileLoader` as the profile registry, and
    described a VitePress docs site on branch `design/specimen-hero`. Updated to the
    unified runner, profile YAMLs, Astro site. Still worth a pass: the top of the file
    says "Do not … pull in native helpers" without noting the optional Rust engine
    tiers (`native`/`ffi`) now shipped in the platform gems.

## Suggested order of attack

1. Regenerate the two large read goldens (item 2) — unblocks `corpus-large`.
2. Fix COLR parsing (item 11) + `Ufo::Compile::Colr` record size (item 12) with specs.
3. Fix `PfbGenerator#weight` (item 8) and the stale `options:` keyword (item 14).
4. Land PR #454 once upstream lutaml allows (item 3); align `release.yml`.
5. Close/refresh #192 and #247 remains the long pole; pick up remaining Stitcher and
   Variable Subsetter design items (5, 4).

## Review log

- Round 1: initial inventory (parity, large goldens, 4.1, Ractor, CHANGELOG, docs,
  engine #192, multi-language faces).
- Round 2: verified #192 gaps against `native.rb`/`byte_ops.rb`/`ffi.rb` (all listed
  gaps served); added Stitcher open bugs and the `PfbGenerator#weight` dead method; split
  design tail from docs; confirmed docs build and 0 broken links; confirmed PyPI 404s
  and npm published state.
- Round 3: checked Stitcher bug status against code/specs — compound-glyph bug has a
  regression spec (machine-local path, skipped on CI), gid-cap is a hard 65535 decision;
  added the docs-count drift guard idea; confirmed remaining `respond_to?` sites'
  categories; confirmed CHANGELOG contradiction with `AUTO_ORDER`.
- Round 4: ran `Runner.profile_names` and `REQUIREMENT_CLASS_MAP` against the docs —
  profiles/counts match, but requirement types are 17, not 13 (fixed in comparisons +
  migrations pages); found and fixed four stale doc/instruction sources
  (`docs/guide/validation.md`, `docs/VARIABLE_FONT_OPERATIONS.adoc`,
  `docs/FEATURE_PARITY.adoc`, `CLAUDE.md`); confirmed `Fontisan.validate` ignores its
  `options:` keyword (`lib/fontisan.rb:307`), `Tables::Os2` exposes only
  `us_weight_class` (`os2.rb:25`), and `gem-build.yml` still caps at Ruby 4.0 while
  `release.yml` pins 3.4 with no `rake-compiler-dock` rc2 step (fontist's release.yml
  has the rc2 pattern to mirror); rebuilt docs after edits (102 sitemap URLs).
- Round 5: found PR #454 (Ruby 4.1 native builds) and traced its CI — gem-build green
  except the pre-existing JRuby lutaml bug; rake 4.1 legs blocked by lutaml lacking a
  4.1 platform gem; Windows 3.4 rake segfaulted (Ruby 3.4.13 `[BUG] Segmentation fault`
  in BinData `define_singleton_method` at `colr.rb:257`). Timed `table("COLR")` on
  TwemojiMozilla: 9.3s for 33,179 layer records (per-record BinData cost ~170-300µs) —
  new item 11. Found `Ufo::Compile::Colr` packs 3-byte LayerRecords (`pack("nC")`,
  `LAYER_RECORD_SIZE = 3`) vs the 4-byte spec record, uncovered by its header-only
  spec, and that the builder is orphaned (autoloaded, never called) — new item 12.
- Round 6: fixed the CHANGELOG (item 10) and verified the engine pin against
  `Cargo.lock`/crates.io (0.1.0 published 2026-12-21; gem pins rev 386cf7c from
  2026-12-22) and corrected the stale ext `Cargo.toml` crates.io comments; caught
  `docs/guide/engines.md` claiming Ruby 4.1 in the published platform matrix while
  gem-build caps at 4.0 — corrected; softened the site meta/hero "100% Pure Ruby" to
  "pure Ruby core with optional precompiled Rust tiers"; rebuilt docs (102 sitemap
  URLs). No further discrepancies found in the profile counts, requirement table,
  sidebar links or the Ractor/engine docs.
