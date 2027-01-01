---
title: Engines
---

# Engines

The path-based operations of `Fontisan::Reference` (`read`, `outline_hashes`, `audit`, `audit_dir`, `scan`, `convert`, `extract`, `instance`, `glyph_ids`, `subset`) can run on one of three engine tiers. All tiers return the same results; they differ in speed.

| Tier | What it is |
|---|---|
| `ruby` | The pure Ruby implementation. Always available. |
| `native` | A compiled Rust extension (`Fontisan::Native`) loaded into the Ruby process. |
| `ffi` | A bundled Rust shared library (`Fontisan::Ffi`) called through the `ffi` gem, which is not a runtime dependency of fontisan. |

Reference timings on macOS arm64 (see `BENCHMARKS.md`, local run, not CI), native versus Ruby:

| Operation | Speedup |
|---|---|
| `audit` (one file) | 30x |
| `audit_dir` | 8.2x |
| `scan` (directory) | 3.9x |

Peak memory of a directory scan is about 4% lower on the native tier.

## Selecting an engine

Set `FONTISAN_ENGINE` before the process starts. Unset or empty means `auto`:

| Value | Behaviour |
|---|---|
| `ruby` | Use the Ruby tier only. |
| `native` | Use the native tier. |
| `ffi` | Use the ffi tier. |
| `auto` | The default. The first available tier in the order native, ffi, ruby; the phase-3 gates passed (fontisan#160), so native serves wherever the gem bundles the extension. |

```sh
FONTISAN_ENGINE=native FONTISAN_ENGINE_STRICT=1 fontisan convert MyFont.ttf --to woff2 --output out.woff2
ruby -e 'require "fontisan"; p Fontisan::Reference.audit("MyFont.ttf").first.family_name'
```

Any other value raises `Fontisan::Engine::ConfigError`.

### Command line

The same variables apply to the CLI, but only for the commands that go through the engine: `convert`, `unpack`, `subset` and `instance`. Each routes only its plain cases: `convert` a single-target conversion (several targets, instance coordinates, conversion options, hinting, a collection target format, compression options or a font index run on Ruby); `subset` by `--text` or `--unicode` with the `pdf`, `web` or `minimal` profile; `instance` of a TrueType variable font by axis coordinates to the same format (`--to`, `--named-instance` and `--list-instances` run on Ruby). Every other command (`info`, `validate`, `export`, `pack`, and so on) runs on Ruby.

## Strict mode

If a forced tier (`native` or `ffi`) is not available, fontisan falls back to Ruby silently. Set `FONTISAN_ENGINE_STRICT=1` (also `true`, `yes`, `on`; `0`, `false`, `no`, `off` leave it off, anything else raises `Fontisan::Engine::ConfigError`) to raise `Fontisan::Engine::TierUnavailable` instead:

```sh
FONTISAN_ENGINE=native FONTISAN_ENGINE_STRICT=1 ruby -rfontisan -e 'Fontisan::Reference.audit("MyFont.ttf")'
```

Strict mode does not apply to operations a tier cannot serve (see below); those always go to Ruby.

## Which tier served a call

`Fontisan::Engine.served_by(operation)` returns the tier (a Symbol) that served the last call of that operation in the current process, or `nil` if there was none.

```ruby
ENV["FONTISAN_ENGINE"] = "auto"
Fontisan::Reference.audit("MyFont.ttf")
Fontisan::Engine.served_by(:audit)   # => :native
```

`Fontisan::Engine.scan(paths)` and `Fontisan::Engine.audit_dir(dir)` return the same rows as the `Reference` methods with `served_by` set on each row or entry. Results of the `Reference` methods themselves do not change with the tier.

## What stays on Ruby

The full capability matrix (a 2026-11 audit of the engine tier, `lib/fontisan/native.rb` / `lib/fontisan/ffi.rb` option gates). Everything not marked "Ruby only" serves from the selected tier, byte-identical to the Ruby tier except the WOFF2 encode's Brotli stream (see below); the `parity` workflow proves this per platform:

| Operation | native / ffi serve | Ruby only |
|---|---|---|
| `read` (metadata/full, lazy) | every format the engine reads, dfont and Type 1 (PFB/PFA) included; a Type 1 file still serves the facade's own measured surface — the loader parses the container, then the read raises the `Type1Font` `NoMethodError` (#192 gap 4, fontisan-rs#18); COLR fonts carry the parsed table in the `colr` section (version, colour glyph IDs, v0 records, resolved v1 paint graphs and clip boxes), identically on the Ruby and engine tiers | |
| `audit`, `audit_dir` (+ `validate`) | engine-readable files and directories; a Type 1 file serves the same surface, and an `audit_dir` walk serves through the tier with its Type 1 rows handed back to Ruby (each tagged `served_by: "ruby"`) | |
| `scan` | engine-readable files, including Type 1 (PFB/PFA) rows and non-font error rows | |
| `convert` | every engine-readable input and target: single fonts to ttf/otf/woff/woff2/svg/type1 (PFB), collections to ttc/otc/woff2/dfont; the WOFF encode is byte-identical to the Ruby tier's libz (the engine's pure-Rust port of zlib 1.3.1's level-6 deflate); an `.otc` input carries the caller's source hint (#192 gap 7). Type 1 sources serve too (fontisan-rs#18): PFB/PFA → OTF/TTF are byte-identical to Ruby, and unsupported targets reproduce Ruby's error. To `type1`: every sfnt source serves from the tier, byte-identical to Ruby (`glyf` and CFF, variable sources too). A single font to a collection target reproduces Ruby's error, and a dfont source reproduces Ruby's errors for every target | |
| `extract` (collection member) | collections | |
| `instance` (TTF variable font) | single fonts; COLR v1 variation data (`PaintVar*`, `VarColorLine`, `VarAffine2x3`, variable clip boxes) is resolved and the table rewritten statically, byte-identical to the Ruby tier | |
| `subset` (web/pdf/minimal) | engine-readable single fonts and collections | |
| `glyph_ids` | single fonts, dfonts and collections on both tiers; Type 1 serves the facade's `table` surface (#192 gap 4) | |
| `outline_hashes` | single fonts, dfonts and collections on both tiers; Type 1 serves the facade's `has_table?` surface (#192 gap 4) | |

An SVG font as a *source* is not a format fontisan reads at all (there is no `from: svg` conversion), so it is not a tier question.

The WOFF2 encode is the one byte class that is decoded-exact rather than byte-identical: the engine encodes with the pure-Rust `brotli` encoder, the Ruby tier with the `brotli` gem's C encoder, and the two streams agree on some fonts and differ on others. The decoded tables are identical and the goldens compare them (`decoded-exact`); a brotli-less JRuby has only the engine's encoder.

Also always on Ruby, whichever engine is selected — strict mode does not raise for any of these:

- The object-based API: `Fontisan::Subset::Builder.new(font, ...)` and `Fontisan::Variable::Instancer`. Only the path-based `Reference.subset` and `Reference.instance` can use another tier.
- A FIFO, device or socket as an input path (the engine's released read would block uninterruptibly; Ruby's read is interruptible).
- A file the format detector cannot name: every operation keeps it with Ruby.
- CLI commands other than `convert`, `unpack`, `subset` and `instance`, and the non-plain convert cases listed above (several targets, instance coordinates, conversion options, hinting, a font index).

## Platforms

Platform gems with the native extension and the bundled shared library are published for:

- `x86_64-linux`
- `x86_64-linux-musl`
- `arm64-darwin`
- `x86_64-darwin`
- `x64-mingw-ucrt` (Ruby 3.2 to 4.0)

The `java` gem (JRuby) carries the shared library only (bundled for linux-x86_64, darwin-arm64, darwin-x86_64 and windows-x86_64; no musl or linux-arm64), so it serves the `ffi` tier. It depends on neither `brotli` nor `rb_sys`; a WOFF2 operation that falls to the Ruby tier on this gem raises `Fontisan::Engine::Woff2Unavailable`.

The plain source gem builds the native extension at install time when a Rust toolchain (`cargo`) and the `rb_sys` gem are present. Without them the install still succeeds and fontisan runs on the Ruby tier.

## Ractors

The Ruby tier works inside non-main Ractors. In a non-main Ractor the engine gate
records the call in Ractor-local served/counter state and serves the operation
from the Ruby tier (`super`): the Rust tiers are not loaded there and the
main-Ractor `Engine` state is never touched. `Fontisan::Engine.served_by` and
`Fontisan::Engine.counters` called inside the worker report that worker's
state; after the worker finishes, the main Ractor's state is unchanged.

With a forced tier and strict mode (`FONTISAN_ENGINE=native` plus
`FONTISAN_ENGINE_STRICT=1`, likewise `ffi`), a call from a non-main Ractor
raises `Fontisan::Engine::TierUnavailable` — the requested tier is unavailable
in a worker Ractor. Without strict mode the worker silently runs on Ruby.

Mutable operating state (logger, configuration, cache, engine runtime and
tier probe handles) lives in a `Fontisan::Context`. `Fontisan.context` returns
the default Context of the current Ractor; `Fontisan.with_context(context)`
and the `context:` keyword on the facade, `Reference.*`, `FontLoader`,
`Scan.call` and `Validation::Runner` select an explicit Context without
leaking main-Ractor state into a worker. `Fontisan.info`,
`Fontisan.validate`, `Fontisan::Reference` read/scan/audit/audit_dir/convert/
extract/instance/glyph_ids/subset/outline_hashes and the parsers behind them
are covered by `spec/fontisan/ractor_spec.rb` and
`spec/fontisan/context_spec.rb`. `lib/fontisan/ractor_support.rb` freezes the
BinData and Lutaml caches/snapshots that workers read instead of main-Ractor
class and module state. The specs skip on engines that have no `Ractor`
(JRuby).

## Troubleshooting

### "native tier not available"

With `FONTISAN_ENGINE=native` and `FONTISAN_ENGINE_STRICT=1` you get `TierUnavailable`: the native extension did not load. Check:

```sh
ruby -rfontisan -e 'p Fontisan::Native.available?, Fontisan::Ffi.available?'
```

- `false` on an installed platform gem: the gem was installed on a Ruby version or platform it does not cover. Run `gem list fontisan` and check the platform suffix; install the matching one.
- `false` on a source install: the extension was skipped because `cargo` or `rb_sys` was missing. See below.
- Without strict mode, the same condition silently serves from Ruby; use `Fontisan::Engine.served_by` to confirm which tier ran.

For the ffi tier, `FONTISAN_CDYLIB` can point at a specific shared library file.

### Building from source

Install a Rust toolchain ([rustup](https://rustup.rs)), then reinstall so the extension is compiled:

```sh
gem install rb_sys
gem install fontisan --platform ruby
```

With Bundler, add `gem "fontisan", force_ruby_platform: true` to build from the source gem. Set `FONTISAN_NATIVE_REQUIRED=1` during the install to make a missing toolchain or a failed build an error instead of a silent skip. `FONTISAN_SKIP_CDYLIB=1` skips building the shared library for the ffi tier.
