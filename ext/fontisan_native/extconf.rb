# frozen_string_literal: true

# Builds the :native tier. Degrades cleanly: without a working Rust toolchain
# (both `cargo --version` and `rustc --version` must succeed) or the rb_sys gem,
# or when rb_sys raises while configuring (a Cargo/Ruby target mismatch, a
# cargo shim with no usable rustc), it writes a no-op Makefile, the gem installs
# without the extension, and Fontisan::Native.available? is false, so only the
# :ruby tier serves. Set FONTISAN_NATIVE_REQUIRED=1 to turn that degradation
# into a failure.
#
# A failure at `make` time (a Cargo/Ruby target mismatch on Windows, a missing
# linker, an old rustc) degrades the same way: rb_sys's Makefile is kept as
# Makefile.rb_sys and a wrapper Makefile runs it, turning its failure into a
# warning. Only POSIX-sh-compatible recipe syntax is used (`cmd || echo`), so it
# works under GNU make on Linux/macOS and the RubyInstaller devkit (msys sh).
require "mkmf"
require "fileutils"

RB_SYS_MAKEFILE = "Makefile.rb_sys"

def tool_present?(tool)
  system(tool, "--version", out: File::NULL, err: File::NULL)
rescue SystemCallError
  false
end

# The first of cargo and rustc whose `--version` does not succeed, or nil.
def missing_rust_tool
  %w[cargo rustc].find { |tool| !tool_present?(tool) }
end

def skip_native(reason)
  abort "fontisan: cannot build the native extension: #{reason}" if ENV["FONTISAN_NATIVE_REQUIRED"] == "1"

  # rb_sys may have written (part of) its Makefile before raising.
  FileUtils.rm_f(["Makefile", RB_SYS_MAKEFILE])
  warn "fontisan: skipping the native extension (#{reason}); the :ruby engine tier serves."
  File.write("Makefile", <<~MAKEFILE)
    all:
    install:
    clean:
    distclean:
    .PHONY: all install clean distclean
  MAKEFILE
end

# Wraps the rb_sys Makefile so that a failing build/install/clean leaves the gem
# installed without the extension (unless FONTISAN_NATIVE_REQUIRED=1).
def wrap_rust_makefile
  return if ENV["FONTISAN_NATIVE_REQUIRED"] == "1"

  File.rename("Makefile", RB_SYS_MAKEFILE)
  warning = %(echo "fontisan: the native extension did not build; the :ruby engine tier serves.")
  targets = %w[all install clean distclean].map do |target|
    "#{target}:\n\t$(MAKE) -f #{RB_SYS_MAKEFILE} #{target} || #{warning}\n"
  end
  File.write("Makefile", "#{targets.join}\n.PHONY: all install clean distclean\n")
end

if (missing = missing_rust_tool)
  skip_native("#{missing} not found")
else
  begin
    require "rb_sys/mkmf"
    create_rust_makefile("fontisan/native/fontisan_native") do |r|
      # rb-sys uses Ruby's `CC` as the Rust linker. mswin Ruby 4.1 builds
      # with clang-cl, whose driver does not accept the MSVC linker flags
      # rustc passes directly (`/NOLOGO`, `/DEF:...`) unless they follow
      # `/link`. rustc's MSVC linker invocation is native to lld-link (which
      # ships beside clang-cl and in LLVM installations), so link through
      # lld-link when present; use the bare name so the Visual Studio path's
      # spaces do not split the Makefile command.
      cc = RbConfig::CONFIG["CC"].to_s.split.first.to_s
      if File.basename(cc).match?(/clang-cl(\.exe)?\z/i) && find_executable("lld-link")
        r.extra_rustc_args.push("-C", "linker=lld-link")
      end
    end
    wrap_rust_makefile
  rescue LoadError
    skip_native("the rb_sys gem is not installed")
  rescue StandardError => e
    skip_native("rb_sys could not configure the build: #{e.message}")
  end
end
