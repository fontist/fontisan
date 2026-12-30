# frozen_string_literal: true

module Fontisan
  # Owns the mutable operating state of a Fontisan caller.
  #
  # A Context is complete on its own: it creates its own engine runtime,
  # logger, caches and tier probes, and it never reads or writes another
  # Context's state. `Fontisan.context` returns the default Context of the
  # current Ractor; every public entry point accepts an explicit `context:`
  # keyword for callers that want to isolate state inside one Ractor.
  #
  # Read-only data (constants, profile registries, frozen configuration) is
  # shared between Contexts; mutable state belongs here.
  class Context
    DEFAULT_LOGGER_LEVEL = Logger::WARN

    # Per-Context configuration. Values are caller-owned and are not shared
    # between Contexts.
    attr_reader :config, :cache, :logger

    # Per-Context tier probe state (read and written only by this Context's
    # Ractor through Native/Ffi).
    attr_accessor :native_available, :native_warned, :ffi_available, :ffi_client

    # @param logger [Logger, nil] logger owned by this Context
    # @param config [Hash, nil] mutable configuration for this Context
    def initialize(logger: nil, config: nil)
      @logger = logger || default_logger
      @config = config.is_a?(Hash) ? config.dup : {}
      @cache = {}
      @engine = nil
      @native_available = nil
      @native_warned = false
      @ffi_available = nil
      @ffi_client = nil
    end

    # Replace this Context's logger.
    def logger=(logger)
      @logger = logger
    end

    # This Context's engine runtime (tier registry, served/counters, probe
    # cache). Created lazily so a Context can be constructed inside any
    # Ractor without touching global state.
    def engine
      @engine ||= Engine::Runtime.new
    end

    # Yield this Context for configuration and return the block's result.
    def configure
      yield self if block_given?
      self
    end

    # Forget every piece of mutable state held by this Context. Read-only
    # declarations (registered tiers, validation profiles) stay shared.
    def reset!
      Fontisan.with_context(self) do
        engine.reset!(Engine.registered_tiers, worker: RactorSupport.non_main_ractor?)
      end
      @cache.clear
      @native_available = nil
      @native_warned = false
      @ffi_available = nil
      @ffi_client = nil
      self
    end

    private

    def default_logger
      log = Logger.new($stdout)
      log.level = DEFAULT_LOGGER_LEVEL
      log
    rescue StandardError
      Logger.new(File::NULL)
    end
  end
end
