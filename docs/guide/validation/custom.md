---
title: Custom Validation
---

# Custom Validation

Validation rules are data: profiles are YAML files of requirements, and every
entry point runs the same runner. There are three ways to extend validation.

## 1. Add a profile YAML

Create `lib/fontisan/validation/profiles/<name>.yml` (the `name:` must match
the file name) using the requirement schema from
[Validation Requirements](/guide/validation/helpers). Profiles can `import`
existing profiles and add only the requirements they contribute:

```yaml
name: my_release
description: "Release gate: OpenType compliance plus the Fontspector checks"
import: [opentype, fontspector]
loading_mode: full
severity_threshold: warning
requirements:
  - id: family_name
    type: name_value
    name_id: 1
    severity: error
```

The profile is listed by `fontisan validate --list` and selectable with
`fontisan validate font.ttf --profile my_release` and
`Fontisan.validate("font.ttf", profile: :my_release)`.

Because the profile YAML files are mirrored between the Ruby gem and the Rust
engine (`fontisan-rs/crates/fontisan/src/validation/profiles/`), a new built-in
profile should be added to both repositories; an equality spec pins the mirror.

## 2. Run an explicit requirement list

For applications that compose rules at runtime, evaluate a requirement list
directly against a loaded font. `Fontisan::Validation::Runner.validate_requirements`
accepts any requirement objects implementing `#id`, `#severity` and
`#evaluate(font)`.

```ruby
require "fontisan"

font = Fontisan::FontLoader.load("font.ttf", mode: :metadata)

requirements = [
  Fontisan::Validation::Requirements::TablesRequiredRequirement.new(
    id: "required_tables", severity: "error",
    tables: %w[name head maxp hhea]
  ),
  Fontisan::Validation::Requirements::FieldRangeRequirement.new(
    id: "units_per_em", severity: "error",
    table: "head", field: "units_per_em", min: 16, max: 16384
  ),
]

result = Fontisan::Validation::Runner.validate_requirements(font, requirements)
result.issues.each { |issue| puts "#{issue.category}: #{issue.message}" }
result.check_results.each { |cr| puts "#{cr.check_id}: passed=#{cr.passed}" }
```

### Custom requirement classes

Subclass `Fontisan::Validation::Requirement` and implement `#evaluate(font)`
returning an array of `Models::ValidationReport::Issue` records (an empty array
means the font passed). `#issue` builds an issue with the requirement's `id`
as its category and its configured severity.

```ruby
class HasFamilyNameRequirement < Fontisan::Validation::Requirement
  def evaluate(font)
    name = font.table("name")
    return [issue("name table is missing", location: "name")] unless name
    return [] if name.english_name(1)

    [issue("family name (nameID 1) is missing", location: "name.nameID.1")]
  end
end

req = HasFamilyNameRequirement.new(id: "has_family_name", severity: "error")
Fontisan::Validation::Runner.validate_requirements(font, [req])
```

## 3. Contribute an audit check

Named checks are audit check classes under `Fontisan::Audit::Checks`: a
subclass of `Fontisan::Audit::Check` implements `.call(font)` returning issues
and `.code` returning the check code. A profile refers to it with
`type: check` / `check: <code>`, resolved through
`Fontisan::Audit::CheckRegistry.check_for(code)`.

```ruby
class MyCheck < Fontisan::Audit::Check
  def self.call(font)
    font.table("head") ? [] : [issue(severity: :error, message: "head table is missing")]
  end

  def self.code
    :my_check
  end
end
```

Add a `when :my_check` branch to `Fontisan::Audit::CheckRegistry.check_for` so
profiles can reference the check by code.
