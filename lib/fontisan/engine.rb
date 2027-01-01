# frozen_string_literal: true

module Fontisan
  # Engine selection for the {Fontisan::Reference} operations.
  #
  #   FONTISAN_ENGINE=ruby|native|ffi|auto   (default auto)
  #   FONTISAN_ENGINE_STRICT=1               (no fallback)
  #
  # `auto` resolves to the phase-3 order (fontisan#160, flipped): the Rust
  # native tier when this gem carries it, then the FFI tier, then Ruby —
  # the Ruby tier is the floor, so platforms without the extension keep
  # working. A forced tier that is unavailable
  # falls back to Ruby silently, or raises {TierUnavailable} at setup when
  # strict. An operation (or a path, e.g. dfont) a tier cannot serve always goes to
  # Ruby, strict or not. FONTISAN_MODE and FONTISAN_LAZY are not read here.
  #
  # The Ruby tier is the unmodified Reference implementation; the gate is a
  # module prepended to Reference's singleton, so Reference bodies are
  # untouched. Its output is unchanged (no served_by key), so goldens stay
  # tier-independent; {Engine.scan} and {Engine.audit_dir} return the same
  # rows with a per-row "served_by".
  module Engine
    class Error < Fontisan::Error; end
    class ConfigError < Error; end
    class TierUnavailable < Error; end
    # A WOFF2 operation fell to the Ruby tier on a platform with no `brotli`.
    class Woff2Unavailable < TierUnavailable; end

    SELECTIONS = %w[ruby native ffi auto].freeze
    STRICT_ON = %w[1 true yes on].freeze
    STRICT_OFF = ["", "0", "false", "no", "off"].freeze
    # The order `auto` resolves (fontisan#160, phase-3 gates passed): the
    # Rust native tier first, the FFI tier second, Ruby as the floor.
    AUTO_ORDER = %i[native ffi ruby].freeze
    OPS = %i[read metadata tables outline_hashes audit audit_dir scan convert
             extract instance glyph_ids subset facts
             instance_postscript_name].freeze
    REPLACEABLE_TIERS = %i[native ffi].freeze
    TIER_CONTRACT = %i[available? supports? call].freeze
    FACE_ENTRY = "fontisan/ruby"
    ROW_RECORDER = :fontisan_engine_rows
    IN_OPERATION = :fontisan_engine_in_operation

    Config = Struct.new(:selection, :strict)

    # The Ruby tier: the original Reference methods, captured before the
    # gate is prepended.
    class RubyTier
      def initialize(originals)
        @originals = originals
      end

      def available?
        true
      end

      def supports?(_operation, _path = nil)
        true
      end

      def call(operation, ...)
        @originals.fetch(operation).call(...)
      end
    end

    # Prepended to Reference's singleton: one gate per Reference operation.
    # Explicit method definitions (not define_method): a method defined from
    # a Proc is not callable from a non-main Ractor unless the Proc is
    # shareable. In a non-main Ractor the gate records the call in
    # Ractor-local state and delegates to the Ruby tier (super) so the
    # main-Ractor Engine state is never touched.
    module Gate
      def read(*args, **kwargs, &block)
        Engine.gate(:read, args, kwargs, block)
      end

      def metadata(*args, **kwargs, &block)
        Engine.gate(:metadata, args, kwargs, block)
      end

      def tables(*args, **kwargs, &block)
        Engine.gate(:tables, args, kwargs, block)
      end

      def outline_hashes(*args, **kwargs, &block)
        Engine.gate(:outline_hashes, args, kwargs, block)
      end

      def audit(*args, **kwargs, &block)
        Engine.gate(:audit, args, kwargs, block)
      end

      def audit_dir(*args, **kwargs, &block)
        Engine.gate(:audit_dir, args, kwargs, block)
      end

      def scan(*args, **kwargs, &block)
        Engine.gate(:scan, args, kwargs, block)
      end

      def convert(*args, **kwargs, &block)
        Engine.gate(:convert, args, kwargs, block)
      end

      def extract(*args, **kwargs, &block)
        Engine.gate(:extract, args, kwargs, block)
      end

      def instance(*args, **kwargs, &block)
        Engine.gate(:instance, args, kwargs, block)
      end

      def glyph_ids(*args, **kwargs, &block)
        Engine.gate(:glyph_ids, args, kwargs, block)
      end

      def subset(*args, **kwargs, &block)
        Engine.gate(:subset, args, kwargs, block)
      end

      def facts(*args, **kwargs, &block)
        Engine.gate(:facts, args, kwargs, block)
      end

      def instance_postscript_name(*args, **kwargs, &block)
        Engine.gate(:instance_postscript_name, args, kwargs, block)
      end
    end

    # Mutable Engine state owned by a {Fontisan::Context}. There is one
    # Runtime per Context (hence one per Ractor by default); the Engine module
    # only coordinates immutable tier declarations.
    class Runtime
      attr_accessor :tiers, :served, :counters, :availability,
                    :face_loaded, :loading_face
      attr_reader :mutex

      def initialize
        @mutex = Mutex.new
        @tiers = nil
        @served = {}
        @counters = new_counters
        @availability = {}
        @face_loaded = false
        @loading_face = false
      end

      def reset!(registered_tiers, worker: false)
        mutex.synchronize do
          @served = {}
          @counters = new_counters
          @availability = {}
          @tiers = @tiers.slice(:ruby) if @tiers
        end
        return if worker

        registered_tiers.each_value do |tier|
          tier.reset! if tier.respond_to?(:reset!)
        end
      end

      private

      def new_counters
        Hash.new { |h, k| h[k] = Hash.new(0) }
      end
    end

    @registered_tiers = {}.freeze

    class << self
      # The immutable tier declarations (bundled and self-registered).
      def registered_tiers
        @registered_tiers
      end

      # The active Context's mutable Engine state.
      def runtime
        Fontisan.context.engine
      end

      # Prepend the gates onto +reference+ (once).
      def install(reference)
        Fontisan::RactorSupport.assert_main_ractor!("fontisan engine install")
        current = runtime
        unless reference.singleton_class.include?(Gate)
          current.tiers = { ruby: build_ruby_tier(reference) }.freeze
          reference.singleton_class.prepend(Gate)
          return
        end

        current.tiers ||= { ruby: build_ruby_tier(reference) }.freeze
      end

      # Current configuration from the environment; raises at setup for a
      # bad value or a strict forced tier that is not available.
      def setup!
        if ractor_isolated?
          config = config_from_env
          if config.strict && forced?(config.selection)
            raise TierUnavailable,
                  "FONTISAN_ENGINE=#{config.selection} with " \
                  "FONTISAN_ENGINE_STRICT=1 but a non-main Ractor runs the " \
                  "Ruby tier only"
          end
          return config
        end

        # The gates are installed when Reference loads (autoload); a fresh
        # process, e.g. the CLI, reaches the engine before anything touched it.
        Fontisan::Reference if runtime.tiers.nil?
        if runtime.tiers.nil? && defined?(Fontisan::Reference)
          install(Fontisan::Reference)
        end
        config = config_from_env
        return config unless config.strict && forced?(config.selection)

        tier = config.selection
        unless available?(tier)
          raise TierUnavailable,
                "FONTISAN_ENGINE=#{tier} with FONTISAN_ENGINE_STRICT=1 " \
                "but the #{tier} tier is not available"
        end
        config
      end

      # Tier (Symbol) that serves +operation+ for +path+ under the current config.
      def resolve(operation, path = nil, options = nil)
        config = setup!
        if ractor_isolated?
          require_woff2_support!(operation, path, options) if woff2_operation?(path, options)
          return :ruby
        end
        tier = candidates(config).find do |name|
          available?(name) && supports?(name, operation, path, options)
        end || :ruby
        require_woff2_support!(operation, path, options) if tier == :ruby
        tier
      end

      # Tier that served the last call of +operation+ in this process; nil if none.
      def served_by(operation)
        current = runtime
        current.mutex.synchronize { current.served[operation.to_sym] }
      end

      # { tier => { operation => calls } } since the last {reset!}.
      def counters
        current = runtime
        current.mutex.synchronize do
          (current.counters || {}).transform_values(&:dup)
        end
      end

      # Whether the caller runs in a non-main Ractor (the Ruby tier only).
      def ractor_isolated?
        RactorSupport.non_main_ractor?
      end

      # Record a Ruby-tier operation in the calling Ractor's own state.
      # Yields to the caller (the original Reference method) with the same
      # in-operation guard the main-Ractor dispatch uses.
      def with_ractor_call(operation)
        current = runtime
        current.mutex.synchronize do
          current.served[operation] = :ruby
          table = (current.counters ||= Hash.new { |h, k| h[k] = Hash.new(0) })
          table[:ruby][operation] += 1
        end
        previous = Thread.current[IN_OPERATION]
        Thread.current[IN_OPERATION] = true
        yield
      ensure
        Thread.current[IN_OPERATION] = previous
      end

      # Scan rows with a "served_by" tier name per row.
      def scan(paths)
        scan_pairs(paths).flat_map do |tier, rows|
          rows.map do |row|
            Reference::ScanRow.new(row.merge("served_by" => tier.to_s))
          end
        end
      end

      # audit_dir entries with a "served_by" tier name per entry: the tier
      # that audited that file. A file the serving tier hands back to Ruby
      # (dfont, Type 1 inside a native audit_dir) is recorded as :ruby by the
      # nested call; every other entry carries the tier that served the call.
      def audit_dir(dir, validate: false)
        dir_path = File.path(dir)
        whole = resolve(:audit_dir, dir_path)
        seen = {}
        entries = with_recorder(seen) do
          Reference.audit_dir(dir, validate: validate)
        end
        entries.map do |entry|
          tier = seen[File.join(dir_path, entry.path)] || whole
          Reference::AuditDirRow.new(entry.data.merge("served_by" => tier.to_s))
        end
      end

      # Run +operation+ on the Ruby tier, whatever is selected (a tier handing
      # a file it cannot read back to Ruby).
      def ruby_call(operation, ...)
        return original_reference_call(operation, ...) if ractor_isolated?

        tier_object(:ruby).call(operation, ...)
      end

      # Run a gated Reference operation with an optional explicit context.
      # The context keyword is consumed here so tiers never see it.
      def gate(operation, args, kwargs, block)
        context = kwargs.delete(:context)
        if context
          return Fontisan.with_context(context) do
            gate(operation, args, kwargs, block)
          end
        end
        if ractor_isolated?
          return Reference.wrap_result(operation, with_ractor_call(operation) do
            original_reference_call(operation, *args, **kwargs, &block)
          end)
        end

        dispatch(operation, args, kwargs, &block)
      end

      # Called by the gates.
      def dispatch(operation, args, kwargs, &)
        path = args.first
        path = path.to_s if path.respond_to?(:to_path)
        path = nil unless path.is_a?(String)
        return scan_rows(args, kwargs) if operation == :scan && !args.empty?

        tier = resolve(operation, path, kwargs)
        run(tier, operation, path, args, kwargs, &)
      end

      # The object-based entry points (`Subset::Builder.new(font, ...)`,
      # `Variable::Instancer.new(font)`) are never dispatched: a loaded font's
      # state lives in cached parsed tables, so they always run on Ruby. They
      # call this so that {served_by} reports it; inside a gated call (the
      # Ruby tier's own Reference body) the gate has already recorded the tier.
      def record_ruby(operation)
        if ractor_isolated?
          return if Thread.current[IN_OPERATION]

          current = runtime
          current.mutex.synchronize do
            current.served[operation] = :ruby
            table = (current.counters ||= Hash.new { |h, k| h[k] = Hash.new(0) })
            table[:ruby][operation] += 1
          end
          return
        end
        return if Thread.current[IN_OPERATION]

        record(:ruby, operation, nil)
      end

      # Forget probes, counters, served state and temporary tier overrides.
      def reset!
        runtime.reset!(registered_tiers, worker: ractor_isolated?)
      end

      # Register a provider independently of Reference's lazy installation.
      # Providers survive reset!; reset! on a provider is optional.
      def register_tier(name, mod)
        Fontisan::RactorSupport.assert_main_ractor!("fontisan tier registration")
        validate_registration!(name, mod)
        @registered_tiers = @registered_tiers.merge(name.to_sym => mod).freeze
        runtime.availability.delete(name.to_sym)
      end

      # Override a tier object until reset! (tests, or the extension itself). A bad
      # registration raises here, at setup, never as a silent fallback later.
      def register(name, tier)
        Fontisan::RactorSupport.assert_main_ractor!("fontisan tier registration")
        return register_tier(name, tier) if runtime.loading_face

        validate_registration!(name, tier)
        Fontisan::Reference unless runtime.tiers
        current = runtime
        current.mutex.synchronize do
          current.tiers = current.tiers.merge(name.to_sym => tier).freeze
          current.availability.delete(name.to_sym)
        end
      end

      # Current configuration from the environment; raises for a bad value.
      # Public: the strict-mode contract is load-bearing and tested directly.
      def config_from_env
        selection = ENV.fetch("FONTISAN_ENGINE", "auto").strip.downcase
        selection = "auto" if selection.empty?
        unless SELECTIONS.include?(selection)
          raise ConfigError,
                "FONTISAN_ENGINE=#{selection.inspect} is not one of " \
                "#{SELECTIONS.join(', ')}"
        end

        Config.new(selection.to_sym, strict_from_env)
      end

      private

      def validate_registration!(name, tier)
        unless REPLACEABLE_TIERS.include?(name.to_s.to_sym)
          raise ConfigError,
                "cannot register tier #{name.inspect}: only " \
                "#{REPLACEABLE_TIERS.join(' and ')} can be registered"
        end

        missing = TIER_CONTRACT.reject { |method| tier.respond_to?(method) }
        return if missing.empty?

        raise ConfigError,
              "tier #{name} does not implement #{missing.join(', ')}"
      end

      # 1/true/yes/on is strict; unset, empty and 0/false/no/off is not. Any
      # other value raises, as an unknown FONTISAN_ENGINE does: a typo must not
      # silently leave a service non-strict.
      def strict_from_env
        value = ENV.fetch("FONTISAN_ENGINE_STRICT", "").strip.downcase
        return true if STRICT_ON.include?(value)
        return false if STRICT_OFF.include?(value)

        raise ConfigError,
              "FONTISAN_ENGINE_STRICT=#{value.inspect} is not one of " \
              "#{(STRICT_ON + STRICT_OFF.reject(&:empty?)).join(', ')}"
      end

      # The java-platform gem has no `brotli`: a WOFF2 operation that no other
      # tier took must fail here, at setup, not as a LoadError mid-parse.
      def require_woff2_support!(operation, path, options)
        return unless woff2_operation?(path, options)
        return if Utilities::BrotliWrapper.available?

        raise Woff2Unavailable,
              "#{operation} on WOFF2 needs the ffi tier or the `brotli` gem; " \
              "neither is available. #{Utilities::BrotliWrapper::MISSING_MESSAGE}"
      end

      def woff2_operation?(path, options)
        File.extname(path.to_s).casecmp?(".woff2") ||
          options&.dig(:to).to_s.casecmp?("woff2")
      end

      def forced?(selection)
        %i[native ffi].include?(selection)
      end

      def candidates(config)
        case config.selection
        when :auto then AUTO_ORDER
        when :ruby then [:ruby]
        else [config.selection]
        end
      end

      def build_ruby_tier(reference)
        originals = OPS.to_h do |operation|
          method = reference.singleton_class.instance_method(operation)
          method = method.super_method while method && method.owner == Gate
          [operation, method.bind(reference)]
        end
        RubyTier.new(originals)
      end

      def tier_object(name)
        current = runtime
        current.mutex.synchronize do
          case name
          when :ruby then current.tiers.fetch(:ruby)
          else current.tiers[name] || @registered_tiers[name]
          end
        end
      end

      def available?(name)
        current = runtime
        current.mutex.synchronize do
          return current.availability[name] if current.availability.key?(name)
        end
        result = probe(name)
        current.mutex.synchronize { current.availability[name] = result }
      end

      # Any failure while probing is "not available"; never an exception.
      def probe(name)
        current = runtime
        load_face if REPLACEABLE_TIERS.include?(name) && !current.tiers.key?(name)
        tier_object(name).available? || false
      rescue StandardError, ScriptError
        false
      end

      # The optional face registers its own providers through register. Keep
      # those registrations across resets, just like the bundled providers.
      def load_face
        current = runtime
        return if current.face_loaded

        begin
          current.loading_face = true
          require FACE_ENTRY
          current.face_loaded = true
        rescue LoadError
          # Bundled providers remain usable until they move to the face gem.
          nil
        ensure
          current.loading_face = false
        end
      end

      # A tier may also vet the call's keyword options (`supports_options?`).
      def supports?(name, operation, path, options = nil)
        tier = tier_object(name)
        return false unless tier.supports?(operation, path)
        return true unless options && tier.respond_to?(:supports_options?)

        takes_path = tier.method(:supports_options?).arity.abs > 2
        (takes_path ? tier.supports_options?(operation, options, path) : tier.supports_options?(operation, options)) || false
      rescue StandardError, ScriptError
        false
      end

      def run(tier, operation, path, args, kwargs, &)
        record(tier, operation, path)
        previous = Thread.current[IN_OPERATION]
        Thread.current[IN_OPERATION] = true
        begin
          result = tier_object(tier).call(operation, *args, **kwargs, &)
          Reference.wrap_result(operation, result)
        ensure
          Thread.current[IN_OPERATION] = previous
        end
      end

      def record(tier, operation, path)
        current = runtime
        current.mutex.synchronize do
          current.served[operation] = tier
          table = (current.counters ||= Hash.new { |h, k| h[k] = Hash.new(0) })
          table[tier][operation] += 1
        end
        recorder = Thread.current[ROW_RECORDER]
        recorder[path] = tier if recorder && path
      end

      def scan_rows(args, kwargs)
        raise ArgumentError, "scan takes the paths only" unless kwargs.empty?

        setup!

        scan_pairs(*args).flat_map do |_tier, rows|
          rows.map { |row| Reference::ScanRow.new(row) }
        end
      end

      # [[tier, rows], ...] one pair per path, in input order.
      def scan_pairs(paths)
        Array(paths).map do |path|
          path_s = path.respond_to?(:to_path) ? path.to_path : path
          tier = resolve(:scan, path_s.is_a?(String) ? path_s : nil)
          if ractor_isolated?
            current = runtime
            current.mutex.synchronize do
              current.served[:scan] = :ruby
              table = (current.counters ||= Hash.new { |h, k| h[k] = Hash.new(0) })
              table[:ruby][:scan] += 1
            end
            [tier, original_reference_call(:scan, [path]).to_a]
          else
            record(tier, :scan, nil)
            [tier, tier_object(tier).call(:scan, [path]).to_a]
          end
        end
      end

      # Call the Reference method behind its Gate (the original, un-gated
      # operation) without touching the main-Ractor tier registry.
      def original_reference_call(operation, ...)
        unbound = Fontisan::Reference.singleton_class.instance_method(operation)
        unbound = unbound.super_method if unbound.owner == Gate
        unbound.bind_call(Fontisan::Reference, ...)
      end

      def with_recorder(seen)
        previous = Thread.current[ROW_RECORDER]
        Thread.current[ROW_RECORDER] = seen
        yield
      ensure
        Thread.current[ROW_RECORDER] = previous
      end
    end

    @registered_tiers = { native: Native, ffi: Ffi }.freeze
  end
end
