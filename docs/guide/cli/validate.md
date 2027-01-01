---
title: validate
---

# validate

Validate a font file against a profile.

## Usage

```bash
fontisan validate FONT [options]
```

`FONT` is a single font file (or a TTC/OTC/dfont collection, validated per
face). One input per invocation.

## Options

| Option | Description |
|--------|-------------|
| `-p, --profile PROFILE` | Validation profile (default: `default`) |
| `-l, --list` | List available profiles |
| `-e, --exclude CHECKS` | Exclude specific requirement ids |
| `-f, --format FORMAT` | Output format: `text` (default), `yaml`, `json` |
| `-S, --summary-report` | Summary only |
| `-T, --table-report` | Table format output |
| `-r, --full-report` | Full report |
| `-o, --output FILE` | Write the report to a file |
| `-R, --return-value-results` | Use the exit code to report the result |
| `-W, --suppress-warnings` | Suppress warning output |
| `-v, --verbose` | Verbose output |
| `-i, --font-index N` | Font index for TTC input (default: 0) |
| `-q, --quiet` | Suppress non-error output |

## Profiles

Profiles are YAML data under `lib/fontisan/validation/profiles/` (21 profiles;
`fontisan validate --list` shows all of them). The main ones:

| Profile | Description |
|---------|-------------|
| `default` | Basic model requirements + the 21 default audit checks (default) |
| `indexability` | Fast font discovery (metadata-only, 10 requirements) |
| `usability` | Installation compatibility (34 requirements) |
| `production` | Comprehensive quality (42 requirements) |
| `web` | Web embedding readiness (26 requirements + OTS/WOFF2 checks) |
| `spec_compliance` | Full OpenType spec compliance (42 requirements) |
| `fontspector` | Fontspector parity checks (229 checks: 153 implemented, 76 context-skipped) |

See [Validation Profiles](/guide/validation/profiles) for every profile.

## Examples

### Basic validation

```bash
fontisan validate font.ttf

# Font: font.ttf
# Status: VALID
#
# Summary:
#   Checks performed: 31
#   Passed: 31
#   Failed: 0
```

### With a profile

```bash
fontisan validate font.ttf -p web
```

### Summary only

```bash
fontisan validate font.ttf -S
```

### Table format

```bash
fontisan validate font.ttf -T

# CHECK_ID            | STATUS | SEVERITY | TABLE
# --------------------------------------------------
# required_tables     | PASS   | error    | N/A
# name_version        | PASS   | error    | name
# family_name         | PASS   | error    | name
# head_magic          | PASS   | error    | head
```

### List profiles

```bash
fontisan validate --list
```

## Exit codes

With `-R, --return-value-results`:

| Code | Meaning |
|------|---------|
| 0 | Valid (no issues) |
| 1 | Execution error (unknown profile, unreadable file) |
| 2 | Fatal error found |
| 3 | Error found |
| 4 | Warning found |
| 5 | Info issue found |

Without `-R`, the command exits `0` after printing the report.

## Use in scripts

```bash
# Fail a release when the production profile reports errors or worse
fontisan validate font.ttf -p production -R
status=$?
if [ "$status" -ge 2 ] && [ "$status" -le 3 ]; then
  echo "Validation failed"
  exit 1
fi
```
