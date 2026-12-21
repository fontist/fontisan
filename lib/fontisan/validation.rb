# frozen_string_literal: true

# Autoload hub for the Fontisan::Validation namespace: the unified,
# profile-driven validation system (docs/validation-unification.md; the
# canonical design is fontisan-rs docs/validation.md).
module Fontisan
  module Validation
    autoload :CollectionValidator, "fontisan/validation/collection_validator"
    autoload :Model, "fontisan/validation/model"
    autoload :Profile, "fontisan/validation/profile"
    autoload :Requirement, "fontisan/validation/requirement"
    autoload :Requirements, "fontisan/validation/requirements"
    autoload :Runner, "fontisan/validation/runner"
  end
end
