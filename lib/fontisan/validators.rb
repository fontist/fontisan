# frozen_string_literal: true

# Compatibility shim for the retired Validators DSL. fontist (< 0.5) calls
# `Fontisan::Validators::ProfileLoader.load(:indexability).validate(font)`;
# the returned object runs the unified indexability profile
# (`Fontisan::Validation::Runner`).
module Fontisan
  module Validators
    autoload :ProfileLoader, "fontisan/validators/profile_loader"
    autoload :ProfileValidator, "fontisan/validators/profile_loader"
  end
end
