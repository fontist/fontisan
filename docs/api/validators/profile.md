---
title: Validation::Profile
---

# Validation::Profile

`Fontisan::Validation::Profile` is a `Lutaml::Model::Serializable` model of one
profile YAML file under `lib/fontisan/validation/profiles/`.

## Attributes

```ruby
class Fontisan::Validation::Profile
  attribute :name, :string
  attribute :description, :string
  attribute :import, :string, collection: true, default: -> { [] }
  attribute :loading_mode, :string            # "metadata" or "full"
  attribute :severity_threshold, :string      # "error", "warning" or "info"
  attribute :requirements, Fontisan::Validation::Requirement,
            collection: true, polymorphic: true
end
```

The `requirements` collection is polymorphic on the YAML `type` key
(`Profile::REQUIREMENT_CLASS_MAP`): each requirement type maps to its class in
`Fontisan::Validation::Requirements`.

## Built-in profiles

| Profile | Requirements | Loading |
|---------|--------------|---------|
| `default` | 31 | full |
| `indexability` | 10 | metadata |
| `usability` | 34 | full |
| `production` | 42 | full |
| `web` | 26 | full |
| `spec_compliance` | 42 | full |
| `fontspector` | 229 | full |

The complete set also includes `basic`, `font_book`, `opentype`, `web_font`,
`audit_default`, `structural`, `ots`, `layout`, `variable`, `hinting`,
`hint_bytecode`, `spec`, `per_table`, `strict` and `default`. Run
`fontisan validate --list` for the current list with descriptions.

## Example

```ruby
profile = Fontisan::Validation::Profile.from_yaml(File.read(path))
profile.name          # => "default"
profile.requirements  # => [TablesRequiredRequirement, ...]

resolved = Fontisan::Validation::Runner.profile(:default)
resolved.requirements # imports resolved, deduplicated by id
```

## See Also

- [Validation Profiles](/guide/validation/profiles)
- [Validation Overview](/guide/validation/)
