---
title: Validation Overview
---

# Validation Overview

Fontisan validates fonts with one profile-driven runner. A **profile** is YAML
data — a named, ordered list of **requirements** — and every entry point runs
the same profile data and emits the same issues: `Fontisan.validate`, the CLI,
`Fontisan::Reference.audit`, `Scan` indexability, and the Rust `native` / `ffi`
engine tiers.

Requirements are either generic checks over the typed table models (for
example "`head.units_per_em` is between 16 and 16384") or named audit checks
(from the audit `CheckRegistry`). The profile YAML files in
`lib/fontisan/validation/profiles/` are byte-identical to the ones shipped in
the Rust engine (`fontisan-rs`).

## Built-in profiles

Run `fontisan validate --list` for the full list. The main profiles are:

| Profile | Requirements | Loading | Use case |
|---------|--------------|---------|----------|
| `default` | 31 | full | Basic model requirements + the 21 default audit checks (CLI and API default) |
| `indexability` | 10 | metadata | Fast font discovery and indexing (metadata tables only) |
| `usability` | 34 | full | Font installation compatibility |
| `production` | 42 | full | Comprehensive production quality |
| `web` | 26 | full | Web embedding readiness (web-font requirements + `ots_compatibility`, `woff2_validation`) |
| `spec_compliance` | 42 | full | Full OpenType specification compliance |
| `fontspector` | 229 | full | Fontspector parity checks: upstream universal + OpenType + Google Fonts union (153 implemented, 76 context-skipped) |

The remaining profiles are `basic`, `font_book`, `opentype`, `web_font`,
`audit_default`, and the audit sub-profiles `structural`, `ots`, `layout`,
`variable`, `hinting`, `spec`, `per_table`. See
[Validation Profiles](/guide/validation/profiles) for all of them, their
`import` chains and requirement counts.

## CLI usage

```bash
# Validate with the default profile
fontisan validate font.ttf

# Choose a profile (--profile / -p)
fontisan validate font.ttf --profile web

# List the available profiles
fontisan validate --list

# Exclude individual requirements by id
fontisan validate font.ttf --exclude family_name,postscript_name
```

### Output options

| Option | Meaning |
|--------|---------|
| `-f, --format FORMAT` | Output format: `text` (default), `yaml`, `json` |
| `-S, --summary-report` | Brief summary |
| `-T, --table-report` | Tabular check result report |
| `-r, --full-report` | Full detailed report |
| `-o, --output FILE` | Write the report to a file |
| `-W, --suppress-warnings` | Suppress warning output |
| `-R, --return-value-results` | Use the exit code to report the result |

With `-R`, a passing font exits `0`; failures return `2` (fatal), `3` (error),
`4` (warning) or `5` (info) according to the worst issue found.

Collections (TTC/OTC/dfont) are validated per face and summarised; the
structural collection checks (face count, per-face glyph cap, cmap union) are
the separate `validate-collection` command.

## Ruby API

```ruby
require "fontisan"

# Default profile
report = Fontisan.validate("font.ttf")

# A specific profile
report = Fontisan.validate("font.ttf", profile: :web)

if report.valid?
  puts "Font is valid!"
else
  puts "Font has #{report.summary.errors} errors"
end
```

An unknown profile name raises `ArgumentError` (`Unknown profile: <name>`).

`Fontisan.validate` returns a `Fontisan::Models::ValidationReport`:

```ruby
report = Fontisan.validate("font.ttf", profile: :production)

report.valid?              # => true / false
report.passed?             # alias of valid?
report.status              # => "valid", "valid_with_warnings" or "invalid"
report.profile             # => "production"
report.issues              # => Array<Issue> (severity, category, message, location)
report.summary             # => Summary (errors, warnings, info counts)

# Query results
report.errors              # issues with severity "error"
report.warnings            # issues with severity "warning"
report.info_issues         # issues with severity "info"
report.fatal_errors
report.issues_by_category("family_name")
report.check_results       # one CheckResult per requirement (check_id, passed, severity, messages)
report.checks_performed    # requirement ids in evaluation order
report.failed_checks
report.passed_checks
report.result_of(:family_name)

# Serialize
report.to_yaml
report.to_json
report.to_summary
```

An issue's `category` is the requirement `id` (or the check code for a
`type: check` requirement).

### Reference facade

`Fontisan::Reference.audit(path, validate: true)` runs the `default` profile,
`validate: :fontspector` runs the `fontspector` profile, and any other symbol or
string is a profile name. Validation issues appear in the result under
`validation_issues` and `validation_summary`. `Reference.audit_dir` takes the
same profile name.

## Next Steps

- [Validation Profiles](/guide/validation/profiles) — every profile, its imports and counts
- [Validation Requirements](/guide/validation/helpers) — requirement types and the YAML schema
- [Custom Validation](/guide/validation/custom) — custom profiles, requirement lists and checks
