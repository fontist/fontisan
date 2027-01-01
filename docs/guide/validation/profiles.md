---
title: Validation Profiles
---

# Validation Profiles

A validation profile is YAML data: a name, a description, an optional list of
profiles to `import`, the `loading_mode` (`metadata` or `full`), a
`severity_threshold`, and an ordered list of `requirements`. Profiles live in
`lib/fontisan/validation/profiles/` and are byte-identical to the Rust engine's
`crates/fontisan/src/validation/profiles/`.

```yaml
name: default
description: "Default validation profile: the basic model requirements plus the default audit checks"
import: [basic, audit_default]
loading_mode: full
severity_threshold: warning
```

`import` is resolved depth-first: imported requirements come first in the
order of the `import` list, and a requirement `id` that already appears keeps
its first occurrence. A profile therefore only declares the requirements it
adds on top of its imports.

## Built-in profiles

| Profile | Imports | Requirements | Loading | Purpose |
|---------|---------|--------------|---------|---------|
| `audit_default` | — | 21 | full | The 21 default audit checks |
| `basic` | — | 10 | metadata | Essential identity and structural checks |
| `default` | `basic`, `audit_default` | 31 | full | Default: basic model requirements + the 21 default audit checks |
| `font_book` | `basic` | 34 | full | Font Book installation checks |
| `fontspector` | — | 229 | full | Fontspector parity checks: upstream universal + OpenType + Google Fonts union (153 implemented, 76 context-skipped) |
| `hint_bytecode` | — | 1 | full | Bounded TrueType bytecode and CFF hint validation |
| `hinting` | — | 1 | full | Hinting audit check |
| `indexability` | `basic` | 10 | metadata | Fast validation for font discovery and indexing |
| `layout` | — | 4 | full | Layout audit checks |
| `opentype` | `font_book` | 42 | full | OpenType specification compliance checks |
| `ots` | — | 1 | full | OTS compatibility audit check |
| `per_table` | — | 10 | full | Per-table OpenType conformance audit checks |
| `production` | `opentype` | 42 | full | Comprehensive quality checks |
| `spec` | — | 12 | full | OpenType specification audit checks |
| `spec_compliance` | `opentype` | 42 | full | Full OpenType spec compliance |
| `strict` | — | 1 | full | Strict OpenType specification compliance checks |
| `structural` | — | 3 | full | Structural audit checks |
| `usability` | `font_book` | 34 | full | Basic usability for installation |
| `variable` | — | 1 | full | Variable font audit check |
| `web` | `web_font` | 26 | full | Web font embedding and readiness: web-font requirements + the web audit checks |
| `web_font` | `basic` | 24 | full | Web font readiness checks |

Run `fontisan validate --list` to list the current profiles with their
descriptions.

## Choosing a profile

| Task | Recommended profile |
|------|---------------------|
| Indexing / discovery | `indexability` (metadata loading mode, 10 requirements) |
| Installation compatibility | `usability` |
| General quality check (default) | `default` |
| Release / production quality | `production` |
| Web embedding (`ots_compatibility`, `woff2_validation`) | `web` |
| Full OpenType spec compliance | `spec_compliance` |
| Fontspector parity checks | `fontspector` |
| A focused audit subset | `structural`, `ots`, `layout`, `variable`, `hinting`, `spec`, `per_table` |

The `fontspector` profile carries the 229-check union of upstream
Fontspector's `opentype` (52), `universal` (130, including `opentype`) and
`googlefonts` additions (99): 153 checks are implemented in both engines and
76 are deliberate per-font context skips (sibling fonts, side-car files, file
paths, network, project configuration, external shaping/interpolation). See
[Validation Overview](/guide/validation/) and `docs/VALIDATION.adoc` for the
upstream comparison.

## Adding a profile

Drop a new YAML file in `lib/fontisan/validation/profiles/<name>.yml` whose
`name` matches the file name; it is discovered when the runner loads the
profiles. Keep the matching Rust profile in
`fontisan-rs/crates/fontisan/src/validation/profiles/` byte-identical (an
equality spec pins the mirror). See [Validation Requirements](/guide/validation/helpers)
for the requirement schema and [Custom Validation](/guide/validation/custom)
for programmatic use of requirement lists.
