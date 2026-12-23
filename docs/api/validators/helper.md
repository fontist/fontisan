---
title: Validation Requirements
---

# Validation Requirements

`Fontisan::Validation::Requirement` is the base class for every requirement
class, one per `type:` in the profile YAML
(`Fontisan::Validation::Profile::REQUIREMENT_CLASS_MAP`).

## Base class

```ruby
class Requirement < Lutaml::Model::Serializable
  attribute :id, :string
  attribute :type, :string
  attribute :description, :string
  attribute :severity, :string, default: -> { "error" }

  def evaluate(font)  # => Array<Models::ValidationReport::Issue>
    raise NotImplementedError
  end
end
```

Subclasses call `#issue(message, location:)` to build an issue whose `category`
is the requirement `id` and whose severity is the configured one.

## Requirement types

| `type` | Parameters |
|--------|------------|
| `tables_required` | `tables: [tag, ...]` |
| `field_one_of` | `table`, `field`, `values: [...]` |
| `field_range` | `table`, `field`, `min?`, `max?`, `abs?` |
| `field_relation` | `left`, `op`, `right` |
| `field_any_nonzero`, `field_all_nonzero` | `table`, `fields: [...]` |
| `field_nonempty` | `table`, `field` |
| `name_record` | `platform_id`, `encoding_id`, `language_id` |
| `name_value` | `name_id`, `pattern?` |
| `cmap_unicode_mapping`, `cmap_bmp_coverage`, `cmap_format4`, `cmap_glyph_indices` | semantic (no params) |
| `glyf_accessible`, `glyf_no_clipping`, `glyf_valid_contours` | semantic (no params) |
| `check` | `check: <code>` runs the audit check registered under `<code>` |

Generic requirements read the typed table model through
`Fontisan::Validation::Model.table_field(font, table, field)` (`head`, `hhea`,
`maxp`, `OS/2`, `post`, `name`, `cmap`).

## Programmatic use

```ruby
font = Fontisan::FontLoader.load("font.ttf", mode: :metadata)

requirements = [
  Fontisan::Validation::Requirements::FieldRangeRequirement.new(
    id: "units_per_em", severity: "error",
    table: "head", field: "units_per_em", min: 16, max: 16384
  ),
]

result = Fontisan::Validation::Runner.validate_requirements(font, requirements)
result.issues.each { |issue| puts "#{issue.category}: #{issue.message}" }
```

## See Also

- [Validation Requirements guide](/guide/validation/helpers)
- [Custom Validation](/guide/validation/custom)
