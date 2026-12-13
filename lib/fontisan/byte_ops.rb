# frozen_string_literal: true

module Fontisan
  # Routing rules, result rebuilding and error rebuilding shared by the engine
  # tiers that serve convert, extract, instance and subset
  # ({Fontisan::Native}, {Fontisan::Ffi}). Included into their singleton
  # classes; the methods are private to the tier.
  module ByteOps
    # Convert target codes of the engine (extension and C ABI alike).
    TARGET_CODES = { ttf: 0, otf: 1, woff: 2, woff2: 3, ttc: 4, otc: 5,
                     svg: 6, type1: 7 }.freeze
    SINGLE_TARGETS = %i[ttf otf woff woff2 svg type1].freeze
    COLLECTION_TARGETS = %i[ttc otc woff2].freeze
    # The caller's `.ttc`/`.otc` extension decision for a `ttcf` input
    # (#192 gap 7): the engine's bytes carry no path.
    SOURCE_HINT_CODES = { ttc: 1, otc: 2 }.freeze
    # The sfnt table directory: header size, entry size, and the tags that
    # mean CFF outlines (the `type1` target's Ruby-served source family).
    SFNT_HEADER_SIZE = 12
    SFNT_ENTRY_SIZE = 16
    CFF_TABLE_TAGS = ["CFF ", "CFF2"].freeze
    CONVERT_OPTIONS = %i[to output timestamp quiet].freeze
    SUBSET_PROFILES = %w[web pdf minimal].freeze
    MAX_CODEPOINT = 0x10FFFF
    # The engine's extract index is a u32; a larger one would wrap, not raise.
    MAX_FONT_INDEX = 0xFFFF_FFFF

    BYTE_OPERATIONS = %i[convert extract instance subset].freeze

    # "<ruby class>: <message>": how the engine reports a Ruby exception it
    # mirrors (the byte operations carry one class and one message, no chain).
    FAILURE_MESSAGE = /\A([A-Z]\w*(?:::\w+)*): (.*)\z/m
    # The engine's text for a file that is no font (convert adds a "Conversion
    # failed: " prefix); Ruby's is InvalidFontError.
    UNRECOGNISED_FORMAT_MESSAGE = "unrecognised font format"
    # Prefix of a convert failure that wraps the engine's own message.
    TRANSFORMATION_PREFIX = "Conversion failed: Transformation failed: "
    # Engine messages for bad font data that Ruby raises as InvalidFontError:
    # the WOFF/WOFF2 container decoders ("woff: ...", "woff2: ..."), and the
    # same error as its debug text.
    INVALID_FONT_MESSAGE = /\A(?:woff2?: |Error \{ class: InvalidFont, message: ")/
    # The instancer's own error; convert keeps Fontisan::Error for it, as Ruby does.
    TRUNCATED_TABLE_MESSAGE = "Static instancing: truncated or malformed table"
    # The engine prints the error's Debug form: the message is a Rust string
    # literal and a cause follows it (`, cause: None`).
    DEBUG_ERROR_MESSAGE = /\AError \{ class: InvalidFont, message: "(.*?)"(?:, cause: .*)? \}\z/m
    # The text InvalidAxisError builds from its axis and reason.
    AXIS_MESSAGE = /\AInvalid variation axis '(.*?)': (.*)\z/m
    RUST_ESCAPES = { '\\"' => '"', "\\\\" => "\\", "\\n" => "\n", "\\t" => "\t", "\\r" => "\r" }.freeze

    # The engine's error kinds (fontisan-rs `ErrorKind`, `FONTISAN_KIND_*` of the
    # C ABI), by number. Only the kinds that name one Ruby class are mapped: the
    # others stand for several (InvalidFont: InvalidFontError and RuntimeError;
    # MissingTable: MissingTableError and MissingVariationTableError; Truncated:
    # EOFError and IOError; Io: every Errno), or for none (Other, Unsupported),
    # and fall back to the reported class and message text.
    KIND_CLASSES = {
      2 => "Fontisan::InvalidAxisError",
      3 => "Fontisan::InvalidCoordinatesError",
      6 => "Fontisan::SubsettingError",
      7 => "Fontisan::CorruptedTableError",
      9 => "ArgumentError",
    }.freeze

    private

    # Whether the engine honours +options+ for +operation+ (one of
    # {BYTE_OPERATIONS}); the first reuse point for tier routing.
    def byte_options?(operation, options, path)
      case operation
      when :convert then convert_options?(options, path)
      when :extract then extract_options?(options)
      when :instance then instance_options?(options, path)
      when :subset then subset_options?(options, path)
      else false
      end
    end

    # A collection: `ttcf`, or a WOFF2 whose flavor is `ttcf`.
    def collection_file?(path)
      head = File.binread(path, 8) or return false
      head.start_with?("ttcf") || (head.start_with?("wOF2") && head.byteslice(4, 4) == "ttcf")
    rescue SystemCallError
      false
    end

    # `.otc` decision (card 2f, served since #192 gap 7): Ruby picks a
    # collection's source type from the input path's extension (`.otc` vs
    # anything else); the hint rides the op prefix.
    def otc_hint?(path)
      File.extname(path).casecmp?(".otc")
    end

    # The wire value of the source hint for +path+.
    def source_hint(path)
      otc_hint?(path) ? SOURCE_HINT_CODES.fetch(:otc) : SOURCE_HINT_CODES.fetch(:ttc)
    end

    # A plain sfnt whose outlines are CFF (`CFF ` or `CFF2` in its table
    # directory). The type1 target hands these to Ruby (see {convert_options?});
    # an unreadable or non-sfnt path counts as CFF, so the direction stays with
    # the reference tier rather than serving unverified bytes.
    def cff_source?(path)
      header = File.binread(path, SFNT_HEADER_SIZE)
      num_tables = header.byteslice(4, 2).unpack1("n")
      directory = File.binread(path, num_tables * SFNT_ENTRY_SIZE, SFNT_HEADER_SIZE)
      (0...num_tables).any? do |index|
        CFF_TABLE_TAGS.include?(directory.byteslice(index * SFNT_ENTRY_SIZE, 4))
      end
    rescue SystemCallError, NoMethodError, RangeError, ArgumentError
      true
    end

    # Single target `to:` (no multi-format), a format pair the engine
    # serves, no `coordinates:` / `preserve_hints` / compression knobs.
    def convert_options?(options, path)
      return false unless options.keys.all? { |key| CONVERT_OPTIONS.include?(key) }
      return false unless options[:output].is_a?(String) || options[:output].respond_to?(:to_path)
      return false unless timestamp_option?(options[:timestamp])

      target = convert_target(options[:to]) or return false
      return false unless path.is_a?(String)

      # WOFF encode stays with Ruby for sfnt sources, measured at engine rev
      # 89c64de: the engine's DEFLATE is zlib-rs (fontisan-rs keeps its no-C
      # rule, so it cannot link the libz the Ruby tier uses), and the streams
      # differ on every source - 16 fixtures compared, each with the same
      # header and the same decoded tables, and a different compressed stream
      # per compressible table (TestTTF: 1416 bytes on Ruby, 1404 on the
      # engine). fontisan-rs's own `woff_encode_parity` pins the engine's
      # bytes and documents the same divergence. A WOFF or WOFF2 source keeps
      # the engine - its decode is the brotli-dependent detour (a brotli-less
      # JRuby has no Ruby-side decode or encode, and the engine's bytes for
      # these conversions are identical everywhere).
      if target == :woff
        source = begin
          FontLoader.detect_format(path)
        rescue StandardError
          nil
        end
        return %i[woff woff2].include?(source)
      end

      # The `type1` target keeps CFF sources with Ruby: the engine's CFF walk
      # writes an `hsbw` width of 0 where Ruby writes the glyph's own width
      # (SourceSans3-Regular.otf at the same rev: 62 of 2478 charstrings
      # differ, 43 of them in the width alone; NotoSansJP-Regular.otc likewise).
      # The glyf direction byte-matches, OTTO-flavoured glyf sources included,
      # so it serves. Reopen when the engine's width extraction matches.
      return false if target == :type1 && cff_source?(path)

      (collection_file?(path) ? COLLECTION_TARGETS : SINGLE_TARGETS).include?(target)
    end

    def convert_target(value)
      return nil unless value.is_a?(Symbol) || value.is_a?(String)

      target = value.to_s.downcase.to_sym
      TARGET_CODES.key?(target) ? target : nil
    end

    def timestamp_option?(value)
      value.nil? || value.is_a?(Integer) || value.respond_to?(:to_time)
    end

    def extract_options?(options)
      options.keys.sort == %i[index output_dir] && options[:index].is_a?(Integer) &&
        options[:index].between?(0, MAX_FONT_INDEX) && options[:output_dir].respond_to?(:to_str)
    end

    def instance_options?(options, path)
      return false unless options.keys.all? { |key| %i[coords timestamp].include?(key) }
      return false unless options[:coords].is_a?(Hash) && !path.nil?

      options[:coords].all? { |tag, value| tag.to_s.bytesize == 4 && numeric?(value) }
    end

    def subset_options?(options, path)
      return false unless options.keys.all? { |key| %i[unicodes text profile timestamp].include?(key) }
      return false if path.nil?
      return false unless SUBSET_PROFILES.include?(options.fetch(:profile, "web"))

      text = options[:text]
      return false unless text.nil? || text.is_a?(String)

      Array(options[:unicodes]).all? { |cp| cp.is_a?(Integer) && cp.between?(0, MAX_CODEPOINT) }
    end

    # One Integer face index on any detected input; Type 1 included (its
    # surface serves through the engine, #192 gap 4).
    def outline_hashes_options?(options, path)
      return false unless options.keys.sort == %i[index]
      return false unless options[:index].is_a?(Integer) && options[:index].between?(0, MAX_FONT_INDEX)
      return false unless path.is_a?(String)

      !FontLoader.detect_format(path).nil?
    rescue StandardError
      false
    end

    # A file the shared detector cannot name: the byte operations keep it
    # with Ruby — detector parity is the serving contract, and the engine
    # tier's own supports check declines unknown bytes (native) just the same.
    def undetectable?(path)
      FontLoader.detect_format(path).nil?
    rescue StandardError
      true
    end

    # A detected PFB segment file or PFA header (#192 gap 4): scan keeps
    # these with Ruby; the op surfaces serve through the tiers.
    def type1_file?(path)
      format = FontLoader.detect_format(path)
      !format.nil? && %i[pfa pfb].include?(format)
    rescue StandardError
      false
    end

    # Codepoints and/or text on any engine-readable input; collections
    # included (the engine runs face 0, as Ruby's loader does).
    def glyph_ids_options?(options, path)
      return false unless options.keys.all? { |key| %i[unicodes text].include?(key) }
      return false if path.nil?
      return false if undetectable?(path)

      text = options[:text]
      return false unless text.nil? || text.is_a?(String)

      Array(options[:unicodes]).all? { |cp| cp.is_a?(Integer) && cp.between?(0, MAX_CODEPOINT) }
    end

    def numeric?(value)
      Float(value)
      true
    rescue ArgumentError, TypeError
      false
    end

    # The output path of a convert, after the checks the Ruby tier makes before
    # it converts: the name ConvertCommand gives a single font (an output with no
    # extension gets ".<format>", a ".ttf" dot file keeps its name), never the
    # input file, and its directory exists. A collection is written to the path
    # as given.
    def convert_output(path, output, target)
      output = File.path(output)
      output = Commands::MultiFormatOutput.new(output, [target]).paths.first unless collection_file?(path)
      OutputGuard.check!(path, output)
      dir = File.dirname(output)
      raise ArgumentError, "Output directory not found: #{dir}" unless File.directory?(dir)

      output
    end

    def finish_convert(path, target, output, bytes)
      write_output(output, bytes)
      result = { success: true, input_path: path, output_path: output }
      result.merge!(convert_formats(path, target))
      result.merge(input_size: File.size(path), output_size: bytes.bytesize,
                   **convert_tail(path))
    end

    # Writes as the Ruby tier's convert does: an IO failure is a Fontisan::Error.
    def write_output(output, bytes)
      File.binwrite(output, bytes)
    rescue SystemCallError => e
      raise Fontisan::Error, "Conversion failed: Transformation failed: #{e.message}"
    end

    # An IO failure while extracting (unreadable input, output directory that
    # cannot be made or written) is a Fontisan::Error, as UnpackCommand raises it.
    def unpacking_io
      yield
    rescue SystemCallError => e
      raise Fontisan::Error, "Unexpected error during unpacking: #{e.message}"
    end

    def convert_formats(path, target)
      return { source_format: single_format(path), target_format: target } unless collection_file?(path)

      source = if File.binread(path, 4) == "wOF2"
                 :woff2_collection
               else
                 # Ruby's detect_collection_type: the extension decides
                 # `.otc` vs `.ttc` (gap 7's decision, now reported too).
                 otc_hint?(path) ? :otc : :ttc
               end
      { source_format: source, target_format: target == :woff2 ? :woff2_collection : target }
    end

    # Collections report `num_fonts`; single fonts the variation strategy
    # (an fvar font is converted as an instance, the rest are preserved).
    def convert_tail(path)
      return { num_fonts: collection_font_count(path) } if collection_file?(path)

      { variation_strategy: variable_font?(path) ? :instance : :preserve }
    end

    def single_format(path)
      FontLoader.detect_format(path)
    end

    # A WOFF2 collection is counted from its directory, not decoded: the
    # decode needs `brotli`, which the java platform (JRuby) does not have, and
    # the engine has already served the convert.
    def collection_font_count(path)
      if File.binread(path, 4) == "wOF2"
        return Woff2::CollectionDecoder.new(File.binread(path)).font_count
      end

      FontLoader.load_collection(path).num_fonts
    end

    def variable_font?(path)
      return woff2_tags(path).include?("fvar") if File.binread(path, 4) == "wOF2"

      font = FontLoader.load(path, mode: :metadata, lazy: true)
      font.has_table?("fvar")
    ensure
      font.close if font.respond_to?(:close)
    end

    # Table tags from the WOFF2 table directory, which is stored uncompressed
    # (no `brotli` needed, unlike loading the font).
    def woff2_tags(path)
      File.open(path, "rb") do |io|
        header = Woff2::Woff2Header.read(io)
        Woff2Font.read_table_directory_from_io(io, header).map(&:tag)
      end
    end

    def unix_seconds(timestamp)
      timestamp.respond_to?(:to_time) ? timestamp.to_time.to_i : Integer(timestamp)
    end

    # Raise the Ruby tier's exception: class, message and the cause chain
    # (each cause is raised so that its own #cause is set).
    def raise_failure(details, byte_operation: false)
      class_name, message, causes, kind = details
      klass, message = byte_failure(class_name, message, kind) if byte_operation
      klass ||= exception_class(class_name)
      raised, text = public_failure(klass, message)
      # The leaked Ruby error stays as the cause, as the Ruby tier's does.
      causes = [[class_name, message], *causes] unless raised == klass
      causes = with_wrapper_cause(raised, text, causes)
      cause = nil
      causes.reverse_each { |name, detail| cause = build_exception(name, detail, cause) }
      raise build_instance(raised, text), cause: cause
    end

    # Ruby raises the malformed-font wrapper ({Reference.malformed_font})
    # inside the leaked parser error's rescue, so the live exception chains
    # that leak as its cause. The engine's wrapper message carries the same
    # pair, so the tiers rebuild the cause from it whenever the engine's own
    # cause list does not already end in it.
    def with_wrapper_cause(klass, message, causes)
      return causes unless klass == InvalidFontError

      match = /\AMalformed font data \(([^)]+)\): (.+)\z/m.match(message) or return causes
      leak = Object.const_get(match[1])
      return causes unless Reference::PARSER_LEAKS.any? { |l| leak <= l }

      pair = [leak.name, match[2]]
      causes.last == pair ? causes : [*causes, pair]
    rescue NameError
      causes
    end

    # An engine error that mirrors a Ruby parser leak (EOFError, NoMethodError,
    # ...) is raised as the Ruby tier raises it now: InvalidFontError.
    def public_failure(klass, message)
      return [klass, message] unless Reference::PARSER_LEAKS.any? { |leak| klass <= leak }

      [InvalidFontError, Reference.malformed_message(klass, message)]
    end

    # The Ruby class and message of a failed byte operation, so that a tier
    # never changes what a caller can rescue or match: an engine error that
    # names the Ruby exception it mirrors ("RuntimeError: ...") is unwrapped,
    # and the engine's unrecognised-format error becomes the loader's. A +kind+
    # that names one Ruby class decides it; message text is read only for the
    # other kinds (Other and the ambiguous ones), and when no kind was reported.
    def byte_failure(class_name, message, kind = nil)
      kind_class = KIND_CLASSES[kind]
      return [exception_class(kind_class), message] if kind_class

      if class_name == "Fontisan::Error" && (match = FAILURE_MESSAGE.match(message))
        class_name = match[1]
        message = match[2]
      end
      bare = message.delete_prefix(TRANSFORMATION_PREFIX)
      return [InvalidFontError, FontLoader::UNKNOWN_FORMAT_MESSAGE] if bare.delete_prefix("Conversion failed: ") == UNRECOGNISED_FORMAT_MESSAGE
      return [InvalidFontError, message] if message == TRUNCATED_TABLE_MESSAGE
      return [InvalidFontError, unwrap_debug_message(bare)] if class_name == "Fontisan::Error" && INVALID_FONT_MESSAGE.match?(bare)

      [exception_class(class_name), message]
    end

    # The message inside the engine's Debug text for an InvalidFont error, with
    # the Rust string escapes undone; any other text is returned as it is.
    def unwrap_debug_message(text)
      match = DEBUG_ERROR_MESSAGE.match(text) or return text

      match[1].gsub(/\\[\\"ntr]/) { |escape| RUST_ESCAPES.fetch(escape) }
    end

    # `klass.new(message)`, or the keyword form some Fontisan errors use
    # (`message:` for MissingVariationTableError; `axis:` and `reason:` for
    # InvalidAxisError, split out of its own text); never a failed constructor.
    def build_instance(klass, message)
      klass.new(message)
    rescue ArgumentError
      build_keyword_instance(klass, message)
    end

    def build_keyword_instance(klass, message)
      axis = AXIS_MESSAGE.match(message) if klass <= InvalidAxisError
      return klass.new(axis: axis[1], reason: axis[2]) if axis

      klass.new(message: message)
    rescue ArgumentError
      Fontisan::Error.new(message)
    end

    def build_exception(name, text, cause)
      raise build_instance(exception_class(name), text), cause: cause
    rescue Exception => e # rubocop:disable Lint/RescueException
      e
    end

    def exception_class(name)
      klass = Object.const_get(name)
      klass.is_a?(Class) && klass <= Exception ? klass : Fontisan::Error
    rescue NameError
      Fontisan::Error
    end
  end
end
