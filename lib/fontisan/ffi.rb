# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"
require "rbconfig"
require "fontisan/ffi_platform"

module Fontisan
  # The `:ffi` engine tier: the Rust engine's C ABI (fontisan.h, version 2)
  # loaded through the optional `ffi` gem. It serves the read-side
  # {Fontisan::Reference} operations (read, audit, audit_dir, scan) and the
  # byte operations (convert, extract, instance, subset: card 2f-ffi, the same
  # routing rules as {Fontisan::Native} through {Fontisan::ByteOps}); every
  # other operation, and files the format detector cannot name, are the Ruby
  # tier's.
  #
  # `glyph_ids` is the one operation the tiers split on: the native tier
  # serves it through magnus, this tier through the ABI's OP_GLYPH_IDS
  # (#192 gap 1). A subset's glyph ids still come from the Ruby facade's
  # `glyph_ids` — the engine reads WOFF2 natively, so only a WOFF2 source
  # on a platform without the `brotli` gem takes the decode detour.
  #
  # The `ffi` gem and the shared library are loaded lazily, on the first probe.
  # A missing gem, missing or unloadable library, missing symbol or ABI
  # mismatch makes {.available?} false and never raises.
  #
  # The library is looked up in FONTISAN_CDYLIB (a file path), then in
  # lib/fontisan/ffi/<platform>/ (the java-platform gem, one directory per
  # bundled OS and architecture, see {FfiPlatform}), then in lib/fontisan/ffi/
  # (the platform gems).
  #
  # Tier contract: `available?`, `supports?(operation, path)` and
  # `call(operation, *args, **kwargs)`, as for {Fontisan::Native}.
  module Ffi
    class AbiMismatch < Fontisan::Error; end

    LIBRARY = "fontisan_cdylib"
    OPERATIONS = %i[read audit audit_dir scan convert extract instance subset
                    glyph_ids outline_hashes facts
                    instance_postscript_name].freeze

    OP_CONVERT = 1
    OP_EXTRACT = 2
    OP_SUBSET = 6
    OP_INSTANCE = 7
    OP_READ = 8
    OP_AUDIT = 9
    OP_SCAN = 10
    OP_AUDIT_DIR = 11
    OP_GLYPH_IDS = 12
    OP_OUTLINE_HASHES = 4
    OP_FACE_FACTS = 17
    OP_INSTANCE_PSNAME = 18
    FLAG_METADATA = 1
    FLAG_LAZY = 2
    FLAG_VALIDATE = 1
    FLAG_FONTSPECTOR = 2
    FLAG_PROFILE = 4
    SUBSET_FLAG_LAYOUT = 1
    SUBSET_FLAG_LEGACY = 2

    CONVERT_FAILED = 8
    SUBSET_PROFILE_CODES = { "pdf" => 0, "web" => 1, "minimal" => 2 }.freeze
    FIXED_ONE = 65_536

    class << self
      include ByteOps

      # Probe: true only when the `ffi` gem and a compatible library both load.
      def available?
        return false if Fontisan::RactorSupport.non_main_ractor?

        context = Fontisan.context
        return context.ffi_available unless context.ffi_available.nil?

        context.ffi_available = probe
      end

      # Forget the memoised probe and the loaded library.
      def reset!
        Fontisan::RactorSupport.assert_main_ractor!("fontisan ffi reset")
        context = Fontisan.context
        context.ffi_client = nil
        context.ffi_available = nil
      end

      # Whether this tier serves +operation+ for +path+.
      def supports?(operation, path = nil)
        return false unless available? && OPERATIONS.include?(operation)

        # A file the detector cannot name stays with Ruby on every operation
        # (the regular-file check comes first: detection reads bytes, and
        # reading a FIFO would block). Type 1 is served through every op the
        # engine reads since fontisan-rs#18.
        return false if path.is_a?(String) && File.file?(path) && undetectable?(path)

        case operation
        when *ByteOps::BYTE_OPERATIONS then path.is_a?(String) && File.file?(path)
        when :audit_dir then path.nil? || File.directory?(path)
        when :facts, :instance_postscript_name then path.is_a?(String) && File.file?(path)
        else path.nil? || File.file?(path)
        end
      end

      # Options the engine honours; anything else is served by Ruby. The
      # read-side operations check their own options and fall back inside.
      def supports_options?(operation, options, path = nil)
        if ByteOps::BYTE_OPERATIONS.include?(operation)
          return false unless byte_options?(operation, options, path)

          return operation != :instance || fixed_coordinates?(options[:coords])
        end
        return glyph_ids_options?(options, path) if operation == :glyph_ids
        return outline_hashes_options?(options, path) if operation == :outline_hashes
        return options.empty? if operation == :facts
        return psname_options?(options, path) if operation == :instance_postscript_name

        OPERATIONS.include?(operation)
      end

      def call(operation, *, **)
        raise Fontisan::Error, "ffi tier cannot serve #{operation}" unless OPERATIONS.include?(operation)
        raise Fontisan::Error, "ffi tier cannot serve #{operation}: library not loaded" unless available?

        __send__(:"serve_#{operation}", *, **)
      end

      private

      def client
        Fontisan.context.ffi_client
      end

      # The instance request carries each coordinate as a signed 16.16 Fixed.
      # A value that is not finite, does not fit, or is not an exact multiple
      # of 1/65536 would be rounded or wrapped (1e9 became -13824.0), so the
      # engine would build a different font than the Ruby and native tiers;
      # those requests go to Ruby.
      def fixed_coordinates?(coords)
        coords.each_value.all? do |value|
          scaled = Float(value) * FIXED_ONE
          scaled.finite? && scaled.abs < 2**31 && scaled == scaled.round
        end
      end

      def probe
        require "fontisan/ffi/client"
        path = library_path or return false
        Fontisan.context.ffi_client = Client.new(path)
        true
      rescue StandardError, ScriptError
        Fontisan.context.ffi_client = nil
        false
      end

      def library_path
        override = ENV.fetch("FONTISAN_CDYLIB", "").strip
        return override unless override.empty?

        extension = case RbConfig::CONFIG["host_os"]
                    when /darwin/ then "dylib"
                    when /mswin|mingw|cygwin/ then "dll"
                    else "so"
                    end
        prefix = extension == "dll" ? "" : "lib"
        file = "#{prefix}#{LIBRARY}.#{extension}"
        platform = FfiPlatform.dir
        bundled = platform && File.expand_path("ffi/#{platform}/#{file}", __dir__)
        bundled && File.file?(bundled) ? bundled : File.expand_path("ffi/#{file}", __dir__)
      end

      # Writes the converted font to +output+; returns the ConvertCommand hash.
      def serve_convert(path, output:, timestamp: nil, **options)
        path = File.path(path)
        target = convert_target(options.fetch(:to))
        output = convert_output(path, output, target)
        stamp = timestamp ? unix_seconds(timestamp) : Time.now.to_i
        prefix = [ByteOps::TARGET_CODES.fetch(target), source_hint(path), stamp].pack("NNq>")
        bytes = byte_op(OP_CONVERT, prefix + File.binread(path))
        finish_convert(path, target, File.path(output), bytes)
      end

      # Same file layout as UnpackCommand: <output_dir>/<basename>.
      def serve_extract(path, index:, output_dir:)
        payload = byte_op(OP_EXTRACT, [index, source_hint(path), 0, 0].pack("NNNN") +
          unpacking_io { File.binread(File.path(path)) })
        length = payload.unpack1("N")
        name = payload.byteslice(4, length).force_encoding(Encoding::UTF_8)
        unpacking_io do
          FileUtils.mkdir_p(output_dir)
          File.join(output_dir, name).tap { |out| File.binwrite(out, payload.byteslice(4 + length..)) }
        end
      end

      def serve_instance(path, coords:, timestamp: nil)
        _ = timestamp
        axes = coords.map { |tag, value| tag.to_s.b + [(Float(value) * FIXED_ONE).round].pack("l>") }
        byte_op(OP_INSTANCE, [axes.size].pack("N") + axes.join + File.binread(File.path(path)))
      end

      def serve_subset(path, unicodes: nil, text: nil, profile: "web", timestamp: nil, layout_subset: true)
        _ = timestamp
        path = File.path(path)
        gids = subset_glyph_ids(path, unicodes, text)
        head = [SUBSET_PROFILE_CODES.fetch(profile.to_s), gids.size, 0, 0].pack("NNNN")
        flags = layout_subset ? SUBSET_FLAG_LAYOUT : SUBSET_FLAG_LEGACY
        byte_op(OP_SUBSET, head + gids.pack("N*") + File.binread(path), flags)
      end

      # The standalone glyph-id lookup (ABI 2, OP_GLYPH_IDS): the engine reads
      # the cmap, so a WOFF2 source needs no `brotli` here, unlike subset's
      # own gid computation which still goes through the Ruby facade.
      def serve_glyph_ids(path, unicodes: nil, text: nil)
        path = File.path(path)
        codepoints = Array(unicodes).map(&:to_i) + text.to_s.codepoints
        name = File.basename(path)
        input = [name.bytesize].pack("N") + name.b +
          [codepoints.size].pack("N") + codepoints.pack("N*") +
          File.binread(path)
        byte_op(OP_GLYPH_IDS, input).unpack("N*")
      end

      # The facade's outline_hashes (ABI 3, OP_OUTLINE_HASHES): the engine's
      # canonical JSON row with string keys (#192 gap 2).
      def serve_outline_hashes(path, index: 0)
        require "json"
        path = File.path(path)
        input = [index, 0, 0, 0].pack("NNNN") + File.binread(path)
        JSON.parse(byte_op(OP_OUTLINE_HASHES, input))
      end

      # Glyph ids of a subset request. A WOFF2 source on a platform without the
      # `brotli` gem (the java gem on JRuby) cannot be read by the Ruby tier, so
      # the engine decodes it (a convert to the same flavor) and the Ruby tier
      # reads the cmap of that SFNT, under the source's own basename.
      def subset_glyph_ids(path, unicodes, text)
        return ruby(:glyph_ids, path, unicodes: unicodes, text: text) unless woff2_without_brotli?(path)

        Dir.mktmpdir("fontisan-ffi-subset") do |dir|
          decoded = File.join(dir, File.basename(path))
          File.binwrite(decoded, decode_woff2(path))
          ruby(:glyph_ids, decoded, unicodes: unicodes, text: text)
        end
      end

      def woff2_without_brotli?(path)
        File.binread(path, 4) == "wOF2" && !Utilities::BrotliWrapper.available?
      end

      def decode_woff2(path)
        input = File.binread(path)
        target = input.byteslice(4, 4) == "OTTO" ? :otf : :ttf
        byte_op(OP_CONVERT, [ByteOps::TARGET_CODES.fetch(target), 0, 0].pack("NNq>") + input)
      end

      # Per-face facts (ABI 3, OP_FACE_FACTS): one canonical face-facts
      # document per face, already in the Reference.facts schema (font units
      # rounded to integers, raw 16.16 axes); the Ruby side normalises the
      # JSON object keys to the canonical sorted form.
      def serve_facts(path)
        path = File.path(path)
        count = facts_face_count(path)
        return ruby(:facts, path) if count.nil?

        bytes = load_font_bytes(path)
        Array.new(count) do |index|
          input = [index, 0, 0, 0].pack("NNNN") + bytes
          reply = client.call(OP_FACE_FACTS, input, 0)
          Reference.normalize(facts_reply(reply))
        end
      end

      # The face count of the file: Ruby's own loader decides it (a collection
      # header read), so the engine's per-face calls match Reference.facts;
      # a file Ruby's loader cannot count stays with the Ruby tier (a WOFF2
      # collection on a brotli-less platform raises the same error there).
      def facts_face_count(path)
        Reference.__send__(:face_count, path)
      rescue StandardError, ScriptError
        # A WOFF2 collection on a brotli-less platform: the member count is a
        # header field (collection directory: version u32, numFonts u32 at
        # byte 52), no decompression needed; the engine decodes each face.
        dir = File.binread(path, 56).to_s
        return nil unless dir.start_with?("wOF2") && dir.byteslice(4, 4) == "ttcf" && dir.bytesize >= 56

        dir.byteslice(52, 4).unpack1("N")
      end

      def facts_reply(reply)
        case reply.status
        when Client::OK then JSON.parse(reply.payload)
        when Client::READ_FAILED then raise_reported(JSON.parse(reply.message))
        else raise Fontisan::Error, "fontisan ffi status #{reply.status}: #{reply.message}"
        end
      end

      # The TN 5902 instance PostScript name (ABI 3, OP_INSTANCE_PSNAME):
      # u32 BE face index, u32 BE coord count, the (4-byte tag, i32 BE 16.16
      # value) coordinates, then the font bytes.
      def serve_instance_postscript_name(path, coords: {}, index: 0)
        path = File.path(path)
        axes = coords.map do |tag, value|
          tag.to_s.b + [(Float(value) * FIXED_ONE).round].pack("l>")
        end
        input = [index, axes.size].pack("NN") + axes.join + load_font_bytes(path)
        reply = client.call(OP_INSTANCE_PSNAME, input, 0)
        case reply.status
        when Client::OK
          name = reply.payload.to_s.dup.force_encoding(Encoding::UTF_8)
          name.empty? ? nil : name
        when Client::READ_FAILED
          raise_reported(JSON.parse(reply.message))
        else
          raise Fontisan::Error, "fontisan ffi status #{reply.status}: #{reply.message}"
        end
      end

      # The payload of a byte operation; a failure is raised as the Ruby
      # exception the message names (the ABI carries no cause chain).
      def byte_op(operation, input, flags = 0)
        reply = client.call(operation, input, flags)
        return reply.payload if reply.status == Client::OK

        raise_byte_failure(reply)
      end

      def raise_byte_failure(reply)
        if reply.status == CONVERT_FAILED
          class_name, message = reported_failure(reply)
          if class_name
            klass, message = public_failure(*byte_failure(class_name, message, reply.kind))
            raise build_instance(klass, message)
          end
        end

        raise Fontisan::Error, "fontisan ffi status #{reply.status}: #{reply.message}"
      end

      # The class name and message of a failed byte operation: the engine's
      # "<class>: <message>" text, or the bare text under a kind that names its
      # class (byte_failure then takes the class from the kind).
      def reported_failure(reply)
        match = ByteOps::FAILURE_MESSAGE.match(reply.message)
        return [match[1], match[2]] if match

        [Fontisan::Error.name, reply.message] if ByteOps::KIND_CLASSES.key?(reply.kind)
      end

      def serve_read(path, mode: :metadata, lazy: true)
        return ruby(:read, path, mode: mode, lazy: lazy) unless %i[metadata full].include?(mode)

        path = reference_path(path)
        flags = (mode == :metadata ? FLAG_METADATA : 0) | (lazy ? FLAG_LAZY : 0)
        reply = client.call(OP_READ, File.binread(path), flags)
        return ruby(:read, path, mode: mode, lazy: lazy) if reply.status == Client::UNSUPPORTED

        rows(reply)
      end

      def serve_audit(path, validate: false)
        unless [true, false, nil].include?(validate) || Validation::Runner.profile?(validate)
          return ruby(:audit, path, validate: validate)
        end

        path = reference_path(path)
        input = audit_input(path, validate)
        reply = client.call(OP_AUDIT, input, audit_flag(validate))
        return ruby(:audit, path, validate: validate) if reply.status == Client::UNSUPPORTED

        rows(reply)
      end

      # The audit request input: the source-name prefix and the font bytes,
      # with the profile-name prefix in front for a named profile
      # (FLAG_PROFILE).
      def audit_input(path, validate)
        name_prefix = [File.basename(path).bytesize].pack("N") + File.basename(path).b
        bytes = load_font_bytes(path)
        return name_prefix + bytes if [true, false, nil].include?(validate)

        profile = validate.to_s
        [profile.bytesize].pack("N") + profile.b + name_prefix + bytes
      end

      # The audit flags: `true` the default profile (FLAG_VALIDATE); a profile
      # name FLAG_PROFILE plus the name prefix in the input.
      def audit_flag(validate)
        return FLAG_PROFILE unless [true, false, nil].include?(validate)

        validate ? FLAG_VALIDATE : 0
      end

      # An unreadable file is a Fontisan::Error, as the Ruby loader raises it.
      def load_font_bytes(path)
        File.binread(path)
      rescue SystemCallError => e
        raise Fontisan::Error, "Failed to load font: #{e.message}"
      end

      def serve_scan(paths)
        Array(paths).flat_map do |path|
          reply = client.call(OP_SCAN, Reference.__send__(:path_arg, path, must_exist: false))
          result = reply.status == Client::OK ? decode(reply.payload) : nil
          result = nil if result&.any? { |row| row["status"] == "unsupported" }
          # "status" is the engine's routing marker; Reference rows have none.
          result ? result.map { |row| row.except("status") } : ruby(:scan, [path])
        end
      end

      def serve_audit_dir(dir, validate: false)
        unless [true, false, nil].include?(validate) || Validation::Runner.profile?(validate)
          return ruby(:audit_dir, dir, validate: validate)
        end

        dir = reference_path(dir)
        input = dir
        unless [true, false, nil].include?(validate)
          profile = validate.to_s
          input = [profile.bytesize].pack("N") + profile.b + dir.b
        end
        reply = client.call(OP_AUDIT_DIR, input, audit_flag(validate))
        raise Fontisan::Error, reply.message unless reply.status == Client::OK

        decode(reply.payload).filter_map { |row| dir_entry(dir, row, validate) }
      end

      def dir_entry(dir, row, validate)
        rel = Reference.relative_row_path(dir, row["path"])
        # Like the Ruby and native tiers: nothing below a hidden directory.
        return if rel.split("/").any? { |part| part.start_with?(".") }

        seen_by(File.join(dir, rel), :ffi)
        case row["status"]
        when "ok" then { "path" => rel, "faces" => row["reports"] }
        when "error" then { "path" => rel, "error" => row["error"].slice("class", "message") }
        else ruby_entry(dir, rel, validate)
        end
      end

      # A Type 1 row handed back by the audit_dir walk: the Ruby tier audits it.
      def ruby_entry(dir, rel, validate)
        file = File.join(dir, rel)
        seen_by(file, :ruby)
        { "path" => rel, "faces" => Reference.normalize(Engine.ruby_call(:audit, file, validate: validate)) }
      rescue StandardError => e
        { "path" => rel, "error" => { "class" => e.class.name, "message" => e.message } }
      end

      def seen_by(file, tier)
        recorder = Thread.current[Engine::ROW_RECORDER]
        recorder[file] = tier if recorder
      end

      def reference_path(path)
        Reference.__send__(:path_arg, path)
      end

      def ruby(operation, ...)
        Engine.ruby_call(operation, ...)
      end

      # The rows of a successful read/audit reply, or the Ruby exception the
      # engine reports for a failed one.
      def rows(reply)
        case reply.status
        when Client::OK then decode(reply.payload)
        when Client::READ_FAILED then raise_reported(JSON.parse(reply.message))
        else raise Fontisan::Error, "fontisan ffi status #{reply.status}: #{reply.message}"
        end
      end

      # Packed rows: u32 BE count, then per row u32 BE length + UTF-8 JSON.
      def decode(payload)
        count, = payload.unpack("N")
        offset = 4
        Array.new(count) do
          length = payload.byteslice(offset, 4).unpack1("N")
          row = JSON.parse(payload.byteslice(offset + 4, length))
          offset += 4 + length
          row
        end
      end

      # Raise the reported error as its Ruby class, message and cause chain.
      def raise_reported(report)
        head = report.slice("class", "message")
        klass, message = public_failure(exception_class(head["class"]), head["message"])
        chain = [head, *Array(report["causes"])]
        chain.unshift({ "class" => klass.name, "message" => message }) if klass == InvalidFontError && head["class"] != klass.name
        chain = with_wrapper_cause(klass, chain.first["message"],
                                   chain.map { |info| [info["class"], info["message"]] })
          .map { |(name, detail)| { "class" => name, "message" => detail } }
        raise_chain(chain)
      end

      def raise_chain(infos)
        info, *rest = infos
        return raise(build_error(info)) if rest.empty?

        begin
          raise_chain(rest)
        rescue StandardError => e
          raise build_error(info), cause: e
        end
      end

      def build_error(info)
        klass = begin
          Object.const_get(info["class"])
        rescue NameError
          nil
        end
        return Fontisan::Error.new("#{info['class']}: #{info['message']}") unless klass.is_a?(Class) && klass <= StandardError

        error = klass.new(info["message"])
        return error if error.message == info["message"]

        # Errno classes prefix their text; the report already carries it whole.
        error.define_singleton_method(:message) { info["message"] }
        error
      end
    end
  end
end
