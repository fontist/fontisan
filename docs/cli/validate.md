---
title: validate
---

# validate

Validate fonts against industry-standard profiles.

## Quick Reference

```bash
fontisan validate <font> --profile <profile> [options]
```

## Validation Profiles

Profiles are YAML data under `lib/fontisan/validation/profiles/`; run
`fontisan validate --list` for the full list (21 profiles). The main ones:

| Profile | Description |
|---------|-------------|
| `default` | Basic model requirements + the 21 default audit checks (default) |
| `indexability` | Fast font discovery and indexing (metadata-only) |
| `usability` | Font installation compatibility |
| `production` | Comprehensive production quality |
| `web` | Web embedding readiness (web-font requirements + OTS/WOFF2 checks) |
| `spec_compliance` | Full OpenType specification compliance |
| `fontspector` | Fontspector parity checks (229 checks: 153 implemented, 76 context-skipped) |

See [Validation Profiles](/guide/validation/profiles) for all profiles.

## Options

| Option | Description |
|--------|-------------|
| `-p, --profile NAME` | Validation profile to use |
| `-f, --format FORMAT` | Output format (text, yaml, json) |
| `-e, --exclude CHECKS` | Exclude specific requirements by id |
| `-S, --summary-report` | Brief summary |
| `-T, --table-report` | Tabular report |
| `-r, --full-report` | Full report |
| `-o, --output FILE` | Write the report to a file |
| `-R, --return-value-results` | Exit code reports the result |
| `-W, --suppress-warnings` | Suppress warning output |
| `-v, --verbose` | Show all checks and results |
| `--list` | List available profiles |

## Examples

```bash
# Validate with the default profile
fontisan validate font.ttf

# Validate for web use
fontisan validate font.ttf --profile web

# Validate with the Fontspector checks
fontisan validate font.ttf --profile fontspector

# JSON output
fontisan validate font.ttf --profile opentype --format json
```

## Detailed Documentation

For comprehensive documentation including profile details and validation helpers, see the [validate command guide](/guide/cli/validate).

## See also

For collection-level structural checks (face count, per-face glyph cap,
cmap-union size) on a TTC/OTC/dfont, see
[validate-collection](/cli/validate-collection). The two commands are
complementary: `validate` runs profile-based per-face checks;
`validate-collection` runs collection-level structural checks.
