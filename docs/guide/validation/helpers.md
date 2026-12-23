---
title: Validation Requirements
---

# Validation Requirements

A profile is an ordered list of requirements. Every requirement has an `id`
(unique in the resolved profile; the issue `category`), a `type` (the
evaluator), an optional `description`, and a `severity` (`error` by default,
or `warning`/`info`/`fatal`). There are three kinds of evaluator.

## Generic model requirements

Generic requirements read the typed table model through the field resolver
(`Fontisan::Validation::Model`). Tables and fields come from the typed
`Tables::*` models (`head`, `hhea`, `maxp`, `OS/2`, `post`, `name`, `cmap`).
A table that is absent is skipped (the `tables_required` requirement reports
missing tables); an unknown field name is an `ArgumentError`.

| `type` | Parameters | Passes when |
|--------|------------|-------------|
| `tables_required` | `tables: [tag, ...]` | every listed table is present (one issue per missing table) |
| `field_one_of` | `table`, `field`, `values: [int, ...]` | the field value equals one of `values` |
| `field_range` | `table`, `field`, `min?`, `max?`, `abs?` | the value (or its absolute value with `abs: true`) is inside the inclusive bounds |
| `field_relation` | `left`, `op`, `right` (`op` is `<`, `<=`, `>`, `>=`, `==` or `!=`) | `left <op> right`, where both are model paths such as `head.units_per_em` |
| `field_any_nonzero` | `table`, `fields: [field, ...]` | at least one listed field (or byte of a byte field) is non-zero |
| `field_all_nonzero` | `table`, `fields: [field, ...]` | every listed field is non-zero |
| `field_nonempty` | `table`, `field` | the text/byte field is not empty |
| `name_record` | `platform_id`, `encoding_id`, `language_id` | the `name` table has such a record |
| `name_value` | `name_id`, `pattern?` | the English name string exists, is non-empty and matches the regex `pattern` |

Example from `basic.yml`:

```yaml
  - id: postscript_name
    type: name_value
    name_id: 6
    pattern: "^[A-Za-z0-9-]+$"
    severity: error
  - id: units_per_em
    type: field_range
    table: head
    field: units_per_em
    min: 16
    max: 16384
```

## Semantic requirements

Semantic requirements carry no parameters; each owns the logic for one table
model:

| `type` | Passes when |
|--------|-------------|
| `cmap_unicode_mapping` | the chosen `cmap` subtable maps at least one codepoint |
| `cmap_bmp_coverage` | at least one mapped codepoint is in the BMP (`<= U+FFFF`) |
| `cmap_format4` | a format-4 subtable is present in the `cmap` |
| `cmap_glyph_indices` | every mapped glyph id is below `maxp.num_glyphs` |
| `glyf_accessible` | every glyph in `glyf` parses (glyf fonts only) |
| `glyf_no_clipping` | every non-empty glyph's bounding box lies inside `head`'s box |
| `glyf_valid_contours` | every simple glyph's contour count is non-negative |

## Named audit checks

`type: check` runs the audit check named by `check` (`Audit::CheckRegistry.check_for(code)`).
A check emits its own issues and severities; `severity` on the requirement is
ignored.

```yaml
  - id: ots_compatibility
    type: check
    check: ots_compatibility
```

The `audit_default`, `fontspector`, `structural`, `ots`, `layout`, `variable`,
`hinting`, `spec` and `per_table` profiles are check lists; `web` adds the
`ots_compatibility` and `woff2_validation` checks to `web_font`.

## Evaluation

Requirements are evaluated in order. A requirement that raises becomes the
fatal issue `Check <id> failed to execute: <class>: <message>` (the audit
runner's wrap). The runner returns one `CheckResult` per requirement plus the
flattened issue list; see [Validation Overview](/guide/validation/) for the
report API.

## Where requirements are defined

- YAML profiles: `lib/fontisan/validation/profiles/`
- Requirement classes: `lib/fontisan/validation/requirements/`
- Type → class map: `Fontisan::Validation::Profile::REQUIREMENT_CLASS_MAP`
- Field resolver: `Fontisan::Validation::Model`

The same schema, requirement types and messages exist in the Rust engine
(`fontisan-rs/docs/validation.md`).
