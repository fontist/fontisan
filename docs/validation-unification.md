# Unified model-driven validation (Ruby mirror)

The canonical design is `fontisan-rs/docs/validation.md`
(`crates/fontisan/src/validation/`). This document is the Ruby side's mirror:
same profile data, same requirement types, same messages, same issues.

## Modules

* `Fontisan::Validation` (`lib/fontisan/validation/`) — the unified validation
  namespace. It replaces the legacy `Fontisan::Validators::*` DSL framework.
* `Fontisan::Validation::Profile < Lutaml::Model::Serializable` — profile
  data: `name`, `description`, `import` (list of profile names),
  `loading_mode`, `severity_threshold`, `requirements` (polymorphic on `type`,
  lutaml-model class_map, the svg_conform pattern).
* `Fontisan::Validation::Requirements::*` — one class per requirement type.
  Generic model requirements (`table_required`, `field_range`,
  `field_relation`, ...) read the typed table models (`Tables::*`); semantic
  requirements (`cmap_unicode_mapping`, `glyf_no_clipping`, ...) own their
  table logic; `Check` requirements look a check class up through
  `Audit::CheckRegistry.check_for(code)`.
* `Fontisan::Validation::Runner` — `validate(font, profile:)`:
  resolve the profile (following `import`), evaluate the requirements in
  order, return the issue list plus one check result per requirement.
* Profiles: `lib/fontisan/validation/profiles/*.yml` — byte-identical to
  `fontisan-rs/crates/fontisan/src/validation/profiles/*.yml` (equality spec).

## Entry points (all through the same runner)

* `Fontisan.validate(path, profile: :default)` — loads the font in the
  profile's `loading_mode`, runs the profile, returns a
  `Models::ValidationReport` (`issues`, `summary`, `check_results`,
  `checks_performed`, `status`, `valid`). Unknown profile raises
  `ArgumentError` (`Unknown profile: <name>`).
* `Reference.audit(path, validate:)` / `audit_dir` — `validate: true` is the
  `default` profile, `validate: :fontspector` is `fontspector`, any other
  symbol/string is a profile name. Validation issues land in
  `validation_issues` / `validation_summary` as today.
* CLI `fontisan validate [--profile P]`, `fontisan validate --list` — profiles
  are listed from the unified profile data.
* `Scan` indexability validation — the `indexability` profile.
* Engine tiers: the native and FFI tiers take the profile name
  (`AUDIT_FLAG_PROFILE`); Ruby is the floor; all three emit the same issues
  (goldens).

## Retired

* `lib/fontisan/validators/` (`Validator`, `BasicValidator`,
  `FontBookValidator`, `OpenTypeValidator`, `WebFontValidator`,
  `ProfileLoader`) — the DSL framework. Its 46 checks are now profile data in
  `basic` / `font_book` / `opentype` / `web_font`.
* `Fontisan::Audit::CheckRegistry::PROFILES` — the hardcoded profile lists are
  the profile YAML files. `CheckRegistry.for(profile)` remains as a view:
  the `check` requirements' classes of the resolved profile, falling back to
  `default` for an unknown name (unchanged behaviour); `check_for(code)` stays
  the code → check class mapping.

## Behaviour notes

* `default` is now the union: the basic model requirements **and** the 21
  default audit checks. `audit(validate: true)` gains the basic model
  requirements (goldens regenerated); `Fontisan.validate` gains the audit
  checks. The legacy `production` / `usability` / `spec_compliance` profiles
  still run the full legacy requirement sets by name.
* `web` unifies the legacy web-font validator with the audit `web` checks.
* Issue `category` is the requirement `id` (or the check code for
  `type: check`).
