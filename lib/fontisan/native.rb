# frozen_string_literal: true

require "fileutils"

module Fontisan
  # The `:native` engine tier: the fontisan-rs engine through a magnus
  # extension (`ext/fontisan_native`, built by rb-sys).
  #
  # Tier contract (see {Fontisan::Engine}): `available?`,
  # `supports?(operation, path)`, `supports_options?(operation, kwargs)` and
  # `call(operation, *args, **kwargs)`.
  #
  # The extension returns the same Hash / Array / String shapes as
  # {Fontisan::Reference}: it walks the engine's documents straight into Ruby
  # objects (no JSON text on either side), with the GVL released around each
  # engine call. A failure arrives as {Failure}; {.call} rebuilds the Ruby
  # tier's exception class, message and cause chain from it.
  module Native
    EXTENSION = "fontisan/native/fontisan_native"
    # Cross-compiled platform gems ship one build per Ruby minor, in a
    # directory named for it (rake-compiler's fat-binary layout).
    VERSIONED_EXTENSION = "fontisan/native/#{RUBY_VERSION[/\A\d+\.\d+/]}/fontisan_native".freeze
    ABI_VERSION = 3

    # The fontisan-rs commit both binaries must be built from: the `rev` of the
    # engine pin in ext/*/Cargo.toml, which each build embeds. ABI_VERSION does
    # not move on a repin, so this is what keeps a stale binary from serving old
    # behaviour. A repin seds it with the Cargo files (repin-push162.sh).
    ENGINE_REV = "166afbda79864fdf66b2d7b52273b15bba13e16e"

    # Operations served natively. Convert, extract, instance and subset are
    # path-based only (card 2f): the object-based entry points
    # (`Subset::Builder.new(font, ...)`, `Variable::Instancer.new(font)`) are
    # not Reference operations, so they never reach a gate and stay on Ruby.
    OPERATIONS = %i[read audit audit_dir scan convert extract instance subset
                    glyph_ids outline_hashes facts
                    instance_postscript_name].freeze

    # Raised by the extension for an engine failure; `details` is
    # `[class name, message, [[cause class, cause message], ...], error kind]`;
    # the kind is the engine's `ErrorKind` number (see {ByteOps::KIND_CLASSES}).
    class Failure < StandardError
      attr_reader :details
    end

    # A Rust panic, caught in the extension and surfaced as a Ruby error.
    class Panic < Fontisan::Error; end

    class << self
      include ByteOps

      # Probe: true only when the extension loads and reports the ABI this
      # gem expects. Any load failure (missing library, missing symbol, ABI
      # mismatch, a broken loader) is a plain false, never an exception.
      def available?
        return false if Fontisan::RactorSupport.non_main_ractor?

        context = Fontisan.context
        return context.native_available unless context.native_available.nil?

        context.native_available = probe.tap do |ok|
          warn_unusable(context) unless ok
        end
      end

      # Forget the memoised probe (tests, or after installing the extension).
      def reset!
        Fontisan::RactorSupport.assert_main_ractor!("fontisan native reset")
        Fontisan.context.native_available = nil
      end

      # @return [Boolean] whether the extension serves +operation+ for +path+.
      #   Type 1 is served through the engine since fontisan-rs#18; audit_dir
      #   still hands Type 1 rows back to Ruby; missing files and
      #   non-directories (for audit_dir) stay with the Ruby tier too.
      def supports?(operation, path = nil)
        return false unless available? && OPERATIONS.include?(operation)
        return false unless path.is_a?(String)

        # The regular-file check comes first: detection reads bytes, and
        # reading a FIFO would block. audit_dir serves the walk and hands the
        # Type 1 rows back (audit_with_ruby). Undetectable bytes decline
        # through native_supports_file.
        regular = File.file?(path)

        case operation
        when :audit_dir then File.directory?(path)
        # A FIFO, device or socket is never handed to the extension: it would
        # block in the engine's read with the GVL released, where no signal or
        # Timeout can interrupt it. Ruby's read is interruptible.
        else regular && native_supports_file(path)
        end
      end

      # Options the extension honours; anything else is served by Ruby.
      # +path+ is the call's input path (the Engine passes it when this method
      # takes a third argument): collection inputs and the `.otc` hint decide
      # some of the byte ops.
      def supports_options?(operation, options, path = nil)
        case operation
        when :read then read_options?(options)
        when *ByteOps::BYTE_OPERATIONS then byte_options?(operation, options, path)
        when :glyph_ids then glyph_ids_options?(options, path)
        when :outline_hashes then outline_hashes_options?(options, path)
        when :audit, :audit_dir then audit_options?(options)
        when :scan then options.empty?
        when :facts then options.empty?
        when :instance_postscript_name then psname_options?(options, path)
        else false
        end
      end

      def call(operation, *, **)
        case operation
        when :read then read(*, **)
        when :audit then audit(*, **)
        when :audit_dir then audit_dir(*, **)
        when :scan then scan(*)
        when :convert then convert(*, **)
        when :extract then extract(*, **)
        when :instance then instance(*, **)
        when :subset then subset(*, **)
        when :glyph_ids then glyph_ids(*, **)
        when :outline_hashes then outline_hashes(*, **)
        when :facts then facts(*)
        when :instance_postscript_name then instance_postscript_name(*, **)
        else raise Fontisan::Error, "native tier cannot serve #{operation}"
        end
      rescue Failure => e
        raise_failure(e.details, byte_operation: ByteOps::BYTE_OPERATIONS.include?(operation))
      end

      private

      def probe
        load_extension
        abi_version == ABI_VERSION && engine_rev == ENGINE_REV
      rescue StandardError, ScriptError
        false
      end

      # An extension file that is shipped but does not load or report the
      # expected ABI leaves every call on the Ruby tier. Say so once; the
      # fallback itself is unchanged. No file at all (a source install without
      # cargo) is the normal :ruby gem and stays quiet.
      def warn_unusable(context = Fontisan.context)
        return if context.native_warned || !extension_present?

        context.native_warned = true
        warn "fontisan: the native extension is present but did not load (or has the wrong ABI " \
             "or was built from another engine rev); " \
             "falling back to the Ruby tier. Reinstall the gem or run `bundle exec rake compile`."
      end

      def extension_present?
        [VERSIONED_EXTENSION, EXTENSION].any? { |feature| $LOAD_PATH.resolve_feature_path(feature) }
      end

      def load_extension
        require VERSIONED_EXTENSION
      rescue LoadError
        require EXTENSION
      end

      def abi_version
        respond_to?(:extension_abi_version) ? extension_abi_version : nil
      end

      def engine_rev
        respond_to?(:extension_engine_rev) ? extension_engine_rev : nil
      end

      def read_options?(options)
        return false unless options.keys.all? { |key| %i[mode lazy].include?(key) }

        %i[metadata full].include?(options.fetch(:mode, :metadata)) &&
          [true, false].include?(options.fetch(:lazy, true))
      end

      # `validate:` values the engine serves: false/nil (no checks), true (the
      # default profile) and any validation profile name
      # (`Fontisan::Validation::Runner.profile?`).
      def audit_options?(options)
        options.keys.all?(:validate) &&
          ([true, false, nil].include?(options[:validate]) ||
            Validation::Runner.profile?(options[:validate]))
      end

      # The validation profile name the engine takes: nil for no checks,
      # "default" for true, else the profile name.
      def audit_profile(validate)
        return nil unless validate
        return "default" if validate == true

        validate.to_s
      end

      # Writes the converted font to +output+ and returns the ConvertCommand
      # result hash, rebuilt from the engine's bytes and the input header.
      def convert(path, output:, timestamp: nil, **options)
        path = File.path(path)
        target = convert_target(options.fetch(:to))
        output = convert_output(path, output, target)
        bytes = native_convert(path, ByteOps::TARGET_CODES.fetch(target), source_hint(path),
                               timestamp ? unix_seconds(timestamp) : Time.now.to_i)
        finish_convert(path, target, File.path(output), bytes)
      end

      # Same file layout as UnpackCommand: <output_dir>/<basename>.
      def extract(path, index:, output_dir:)
        name, bytes = native_extract(File.path(path), index, source_hint(path))
        unpacking_io do
          FileUtils.mkdir_p(output_dir)
          File.join(output_dir, name).tap { |out| File.binwrite(out, bytes) }
        end
      end

      def instance(path, coords:, timestamp: nil)
        _ = timestamp
        values = coords.to_h { |tag, value| [tag.to_s, Float(value)] }
        native_instance(File.path(path), values.to_a)
      end

      def subset(path, unicodes: nil, text: nil, profile: "web", timestamp: nil, layout_subset: true)
        _ = timestamp
        path = File.path(path)
        codepoints = Array(unicodes).map(&:to_i) + text.to_s.codepoints
        gids = native_glyph_ids(path, codepoints, File.basename(path))
        native_subset(path, gids, profile.to_s, layout_subset ? true : false)
      end

      # Sorted, unique glyph ids, the same lookup the subset path uses.
      def glyph_ids(path, unicodes: nil, text: nil)
        path = File.path(path)
        codepoints = Array(unicodes).map(&:to_i) + text.to_s.codepoints
        native_glyph_ids(path, codepoints, File.basename(path))
      end

      # The facade's outline_hashes row, rendered by the engine as canonical
      # JSON with string keys (#192 gap 2).
      def outline_hashes(path, index: 0)
        require "json"
        path = File.path(path)
        JSON.parse(native_outline_hashes(path, index))
      end

      def read(path, mode: :metadata, lazy: true)
        native_read(File.path(path), mode == :metadata, lazy)
      end

      # Per-face facts: the engine's canonical face-facts documents (the same
      # schema as Reference.facts), sorted keys as the extension's rows are.
      def facts(path)
        native_facts(File.path(path))
      end

      # The TN 5902 instance PostScript name (nil for a static font).
      def instance_postscript_name(path, coords: {}, index: 0)
        values = coords.to_h { |tag, value| [tag.to_s, Float(value)] }
        native_instance_postscript_name(File.path(path), index, values.to_a)
      end

      def audit(path, validate: false)
        native_audit(File.path(path), audit_profile(validate))
      end

      def scan(paths)
        Array(paths).flat_map { |path| native_scan(File.path(path)) }
      end

      # Same entries as Reference.audit_dir. A file the engine leaves to Ruby
      # (Type 1) is handed back: audited on the Ruby tier and recorded as
      # :ruby.
      def audit_dir(dir, validate: false)
        dir = File.path(dir)
        native_audit_dir_rows(dir, audit_profile(validate)).filter_map do |row|
          rel = Fontisan::Reference.relative_row_path(dir, row["path"])
          next if rel.split("/").any? { |part| part.start_with?(".") }

          dir_entry(dir, row, rel, validate)
        end
      end

      def dir_entry(dir, row, rel, validate)
        case row["status"]
        when "ok" then { "faces" => row["reports"], "path" => rel }
        # The gate records the path it is given and Engine.audit_dir looks it up
        # as File.join(dir, rel); the row's own path has a native separator on
        # Windows, so it would never match.
        when "unsupported" then audit_with_ruby(File.join(dir, rel), rel, validate)
        else
          error = row["error"]
          { "error" => { "class" => error["class"], "message" => error["message"] }, "path" => rel }
        end
      end

      # A Type 1 row handed back by the audit_dir walk: the Ruby tier audits it.
      def audit_with_ruby(file, rel, validate)
        seen_by(file, :ruby)
        { "faces" => Engine.ruby_call(:audit, file, validate: validate), "path" => rel }
      rescue StandardError => e
        { "error" => { "class" => e.class.name, "message" => e.message }, "path" => rel }
      end

      def seen_by(file, tier)
        recorder = Thread.current[Engine::ROW_RECORDER]
        recorder[file] = tier if recorder
      end
    end
  end
end
