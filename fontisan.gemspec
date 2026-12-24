# frozen_string_literal: true

require_relative "lib/fontisan/version"

Gem::Specification.new do |spec|
  spec.name = "fontisan"
  spec.version = Fontisan::VERSION
  spec.authors = ["Ribose Inc."]
  spec.email = ["open.source@ribose.com"]

  spec.summary = "Font analysis tools and utilities for OpenType fonts"
  spec.description = <<~HEREDOC
    Fontisan provides font analysis tools and utilities. It is
    designed as a pure Ruby implementation with full object-oriented architecture,
    supporting extraction of information from OpenType and TrueType fonts (OTF, TTF, OTC, TTC).

    The gem provides both a Ruby library API and a command-line interface,
    with structured output formats (YAML, JSON, text).
  HEREDOC

  spec.homepage = "https://github.com/fontist/fontisan"
  spec.license = "BSD-2-Clause"
  spec.required_ruby_version = ">= 3.0.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/fontist/fontisan"
  spec.metadata["changelog_uri"] = "https://github.com/fontist/fontisan/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  # Specify which files should be added to the gem when it is released.
  # The `git ls-files -z` loads the files in the RubyGem that have been added into git.
  spec.files = Dir.chdir(__dir__) do
    `git ls-files -z`.split("\x0").reject do |f|
      (f == __FILE__) || f.match(%r{\A(?:(?:bin|test|spec|features|corpus)/|\.(?:git|travis|circleci)|appveyor)}) ||
        # The lib-only x64-mingw32 stub builder is CI tooling (#173), not gem content.
        f == "build_mingw32_stub.rb"
    end
  end
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]
  # The :native tier. extconf.rb writes a no-op Makefile without cargo, so a
  # source install on a machine with no Rust toolchain still works (:ruby tier).
  spec.extensions = ["ext/fontisan_native/extconf.rb"]
  # The :ffi tier needs the `ffi` gem and lib/fontisan/ffi/libfontisan_cdylib.*,
  # which only platform gems carry. `ffi` stays OFF the runtime dependencies: it
  # is optional, and `auto` only reaches the ffi tier when the native one is gone.

  spec.add_dependency "base64"
  spec.add_dependency "bindata", "~> 3.0.1"
  spec.add_dependency "brotli", "~> 0.5"
  # leptris is the XML engine behind moxml: a pure-C99 parser consumed
  # through precompiled FFI gems on every supported platform (including
  # aarch64-mingw-ucrt), replacing the nokogiri native build.
  spec.add_dependency "leptris", "~> 1.10", ">= 1.10.11.0"
  spec.add_dependency "logger"
  spec.add_dependency "lutaml", "~> 0.12.44"
  spec.add_dependency "moxml", "~> 0.6.67"
  spec.add_dependency "rb_sys", "~> 0.9"
  spec.add_dependency "thor", "~> 1.3"
end
