# Font Validation

Fontisan validates font files with the unified, profile-driven runner
(`Fontisan::Validation::Runner`).

## Basic Validation

```ruby
require 'fontisan'

# Validate a font file with the default profile
result = Fontisan.validate('font.ttf')

if result.valid?
  puts "Font is valid!"
else
  result.errors.each do |error|
    puts "  - #{error}"
  end
end
```

## Profiles

```ruby
# Choose a profile
result = Fontisan.validate('font.ttf', profile: :production)

# List the available profiles
Fontisan::Validation::Runner.profile_names
```

## Collection Validation

TTC/OTC collections are validated per face:

```ruby
font = Fontisan::FontLoader.load('fonts.ttc', font_index: 0)
report = Fontisan::Validation::Runner.report(font, profile: :default)
```

## Related

- [Validation Overview](/guide/validation/)
- [Validation Profiles](/guide/validation/profiles)
- [Font Conversion](/guide/conversion) - Convert between formats
