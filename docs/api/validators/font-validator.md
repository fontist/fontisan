---
title: Fontisan.validate / Validation::Runner
---

# Fontisan.validate and Validation::Runner

The unified validation entry point. `Fontisan.validate` loads the font in the
selected profile's loading mode and runs `Fontisan::Validation::Runner`.

## Usage

```ruby
require "fontisan"

report = Fontisan.validate("font.ttf")                  # default profile
report = Fontisan.validate("font.ttf", profile: :web)   # any profile name

report.valid?     # => true / false
report.status     # => "valid", "valid_with_warnings" or "invalid"
report.issues     # => Array<Models::ValidationReport::Issue>
report.summary    # => Summary(errors, warnings, info)
```

An unknown profile raises `ArgumentError` (`Unknown profile: <name>`).

## Runner API

```ruby
runner = Fontisan::Validation::Runner
runner.profile_names                 # => every profile name
runner.profile(:default)             # => Validation::Profile (imports resolved)
runner.requirements_for(:default)    # => [Requirement, ...]
runner.validate(font, profile: :web) # => Result(issues:, check_results:)
runner.report(font, profile: :web, font_path: "font.ttf")
```

`Runner.validate_requirements(font, requirements)` evaluates an explicit
requirement list against a loaded font (see
[Validation Requirements](/api/validators/helper)).

The `Fontisan::Reference` facade runs the same profiles:
`Reference.audit(path, validate: true)` (`default`), `validate: :fontspector`
(`fontspector`), or any profile name.

## See Also

- [Validation Guide](/guide/validation/)
- [Validation::Profile](/api/validators/profile)
- [Validation Requirements](/api/validators/helper)
