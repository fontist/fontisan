---
title: Migrate from Font-Validator
---

# Migrate from Font-Validator

This guide helps you migrate from Microsoft's Font-Validator (C#) to Fontisan.

## Overview

Font-Validator is Microsoft's C# tool for font validation. Fontisan provides equivalent validation with additional features, all in pure Ruby.

## Profile Equivalents

| Font-Validator | Fontisan |
|----------------|----------|
| Auto mode | `fontisan validate font.ttf -p indexability` |
| Full mode | `fontisan validate font.ttf -p production` |
| Web mode | `fontisan validate font.ttf -p web` |
| Custom | `fontisan validate font.ttf -p spec_compliance` |

## Validation Profiles

### indexability (Fast)

Equivalent to Font-Validator Auto mode:

```bash
fontisan validate font.ttf -p indexability

# Fast validation for font discovery
# 10 requirements, metadata-only
```

### production (Full)

Equivalent to Font-Validator Full mode:

```bash
fontisan validate font.ttf -p production

# Comprehensive quality checks
# 42 requirements, OpenType spec compliance
```

### web

Equivalent to Font-Validator Web mode:

```bash
fontisan validate font.ttf -p web

# Web embedding readiness
# 26 requirements for web deployment
```

## Command Equivalents

### Basic Validation

**Font-Validator:**
```bash
FontValidator.exe font.ttf
```

**Fontisan:**
```bash
fontisan validate font.ttf
```

### With Profile

**Font-Validator:**
```bash
FontValidator.exe -Profile Auto font.ttf
FontValidator.exe -Profile Full font.ttf
FontValidator.exe -Profile Web font.ttf
```

**Fontisan:**
```bash
fontisan validate font.ttf -p indexability
fontisan validate font.ttf -p production
fontisan validate font.ttf -p web
```

### Output Format

**Font-Validator:**
```bash
FontValidator.exe -Output report.xml font.ttf
```

**Fontisan:**
```bash
fontisan validate font.ttf --format yaml
fontisan validate font.ttf --format json
```

## Output Comparison

### Font-Validator Output

```
=== Font Validation Report ===
File: font.ttf
Overall: PASS

Checks: 50
Passed: 50
Failed: 0
```

### Fontisan Output

```
Font: font.ttf
Status: VALID

Summary:
  Checks performed: 37
  Passed: 37
  Failed: 0

Errors: 0
Warnings: 0
```

## Validation Requirements

Fontisan validation is profile-driven: 21 YAML profiles built from 17
requirement types (generic model requirements, semantic requirements and the
audit checks) plus 21 default audit checks and 229 Fontspector parity checks
(153 implemented, 76 context-skipped).
See [Validation Requirements](/guide/validation/helpers) for details.

## Additional Features

Fontisan provides features not available in Font-Validator:

### Font Conversion

```bash
# Not available in Font-Validator
fontisan convert font.ttf --to otf --output font.otf
fontisan convert font.ttf --to woff2 --output font.woff2
```

### Font Subsetting

```bash
# Not available in Font-Validator
fontisan subset font.ttf --chars "ABC" --output subset.ttf
```

### Collection Support

```bash
# Limited in Font-Validator
fontisan ls family.ttc
fontisan unpack family.ttc --output-dir ./extracted
```

### Variable Font Support

```bash
# Limited in Font-Validator
fontisan info variable.ttf
fontisan instance variable.ttf --wght 700 --output bold.ttf
```

## Feature Comparison

| Feature | Font-Validator | Fontisan |
|---------|----------------|----------|
| Pure Ruby | ❌ (C#) | ✅ |
| .NET required | ✅ | ❌ |
| Validation | ✅ | ✅ |
| Conversion | ❌ | ✅ |
| Subsetting | ❌ | ✅ |
| Collections | Limited | ✅ |
| Variable fonts | Limited | ✅ |
| Type 1 support | ❌ | ✅ |
| Custom validators | ❌ | ✅ |

## Migration Example

### CI/CD Pipeline

**Before (Font-Validator):**
```yaml
# Requires .NET runtime
- run: FontValidator.exe -Profile Full fonts/*.ttf
```

**After (Fontisan):**
```yaml
# Pure Ruby, no runtime dependencies
- run: fontisan validate fonts/*.ttf -p production
```

### Script

**Before:**
```bash
# Windows only
FontValidator.exe -Profile Full font.ttf
if %ERRORLEVEL% neq 0 (
  echo Validation failed
)
```

**After:**
```bash
# Cross-platform
fontisan validate font.ttf
if [ $? -ne 0 ]; then
  echo "Validation failed"
fi
```

## Custom Validation

Fontisan allows custom validation rules as YAML profile requirements,
explicit requirement lists, or custom requirement classes:

```ruby
requirements = [
  Fontisan::Validation::Requirements::FieldRangeRequirement.new(
    id: "units_per_em", severity: "error",
    table: "head", field: "units_per_em", min: 16, max: 16384
  ),
]
Fontisan::Validation::Runner.validate_requirements(font, requirements)
```

See [Custom Validation](/guide/validation/custom) for details.

## Advantages of Fontisan

1. **Pure Ruby** — No .NET runtime required
2. **Cross-platform** — Works on Linux, macOS, Windows
3. **More features** — Conversion, subsetting, collections
4. **Custom validators** — Extensible validation
5. **Variable fonts** — Full support
6. **Type 1** — Legacy format support

## Getting Help

- [Validation Guide](/guide/validation/)
- [CLI Reference](/guide/cli/validate)
- [GitHub Issues](https://github.com/fontist/fontisan/issues)
