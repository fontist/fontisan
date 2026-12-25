# frozen_string_literal: true

# rubocop:disable Style/OneClassPerFile
# Ractor compatibility for the Ruby tier.
#
# Operations run inside a non-main Ractor on the Ruby tier. Two third-party
# and module-level assumptions break the Ractor isolation rules there:
#
# * BinData 3.0.1 materializes its argument processors and accepted-parameter
#   tables lazily into class instance variables (and reads a class variable in
#   its hot path), which a non-main Ractor may neither write nor read unless
#   shareable. The shims below make those caches shareable in the main Ractor,
#   and resolve them without writing class state from a non-main Ractor.
# * Fontisan's own caches and constants must be frozen/shareable (see the
#   callers) and the Engine gate must not touch main-Ractor state.
module Fontisan
  module RactorSupport
    # Read-only, shareable view of a BinData class's accepted parameters.
    class AcceptedParameters
      def initialize(mandatory, optional, default, mutually_exclusive)
        @mandatory = mandatory
        @optional = optional
        @default = default
        @mutually_exclusive = mutually_exclusive
      end

      def mandatory
        @mandatory
      end
      alias mandatory_parameters mandatory

      def optional
        @optional
      end
      alias optional_parameters optional

      def default(_args = nil)
        @default
      end
      alias default_parameters default

      def mutually_exclusive
        @mutually_exclusive
      end
      alias mutually_exclusive_parameters mutually_exclusive

      def all
        (@mandatory + @optional + @default.keys).uniq
      end
    end

    EMPTY_ACCEPTED_PARAMETERS =
      AcceptedParameters.new([].freeze, [].freeze, {}.freeze, [].freeze).freeze

    module_function

    # Whether the caller runs in a non-main Ractor. Always false on engines
    # without Ractor (JRuby) and on the main Ractor.
    def non_main_ractor?
      defined?(Ractor) && Ractor.respond_to?(:main) &&
        !Ractor.current.equal?(Ractor.main)
    end

    # Raise unless the caller is the main Ractor: a public mutator that resets
    # class-level tier state must name its contract before touching it.
    def assert_main_ractor!(operation)
      return unless non_main_ractor?

      raise Fontisan::Error, "#{operation} must be called in the main Ractor"
    end

    # A deeply frozen, shareable copy of +value+. Falls back to +value+ where
    # Ractor is unavailable or the value cannot be made shareable.
    def shareable(value)
      return value unless defined?(Ractor) && Ractor.respond_to?(:make_shareable)
      return value if Ractor.shareable?(value)

      Ractor.make_shareable(value)
    rescue Ractor::Error, TypeError
      value
    end

    # Fallback for an unshareable implicit default Proc (Lutaml's
    # `initialize_empty: true` collection default closes over its Attribute
    # object): a shareable Proc returning an empty Array.
    EMPTY_COLLECTION_DEFAULT =
      shareable(-> { [] })

    # Ractor-local storage for state that must not touch main-Ractor class or
    # module variables. Ractor.current[] is per-Ractor and shared by every
    # thread/fiber of that Ractor; Thread.current[] is the fallback where
    # Ractor-local storage is unavailable (JRuby).
    def store
      if defined?(Ractor) && Ractor.respond_to?(:main) &&
          Ractor.current.respond_to?(:[])
        Ractor.current[:fontisan_ractor_store] ||= {}
      else
        Thread.current[:fontisan_ractor_store] ||= {}
      end
    end

    def local(key)
      store[key]
    end

    def local_set(key, value)
      store[key] = value
    end

    def local_fetch(key)
      store[key] ||= yield
    end

    # A shareable snapshot of a BinData
    # BinData::AcceptedParametersPlugin::AcceptedParameters instance.
    def accepted_parameters_snapshot(params)
      shareable(AcceptedParameters.new(
                  params.mandatory.dup,
                  params.optional.dup,
                  params.default.dup,
                  params.mutually_exclusive.map(&:dup),
                ))
    end

    # Lutaml::Model::Register._resolve_for_child_uncached (private) without
    # the RESOLVE_CACHE constant, which a non-main Ractor may not touch.
    def lutaml_resolve_for_child(child_class, parent_register)
      default_reg = if child_class.is_a?(Class) &&
          child_class.include?(Lutaml::Model::Serialize)
                      child_class.lutaml_default_register
                    end
      return parent_register unless default_reg

      parent_id =
        case parent_register
        when Symbol then parent_register
        when String then parent_register.to_sym
        else
          parent_register.respond_to?(:id) ? parent_register.id : parent_register
        end
      return default_reg if parent_id.nil?
      return default_reg if parent_id == default_reg
      return default_reg if parent_id == Lutaml::Model::Config.default_register

      parent_ctx = Lutaml::Model::GlobalContext.context(parent_id)
      if parent_ctx&.fallback_ids&.include?(default_reg)
        parent_id
      else
        default_reg
      end
    end

    # A shareable snapshot of a BinData DSL parser: its fields container
    # (copied, the field/prototype objects are frozen in place) and the
    # dsl_params hash computed from it. Rebuilt in the main Ractor after every
    # class-body DSL call; served to non-main Ractors via the class ivar.
    def bindata_dsl_snapshot(parser)
      fields = parser.fields
      fields_snapshot = shareable(fields.fontisan_snapshot)
      params = parser.dsl_params
      params = params.merge(fields: fields_snapshot) if params[:fields].equal?(fields)
      shareable({ dsl_params: params, fields: fields_snapshot })
    end

    # Snapshot every BinData class that already has a DSL parser (the core
    # classes are defined before Fontisan's shim loads).
    def seed_bindata_dsl_snapshots!
      ObjectSpace.each_object(Class) do |klass|
        next unless klass.singleton_class.include?(BinData::DSLMixin)

        klass.fontisan_dsl_snapshot!
      end
    end

    # Define every integer class BinData would otherwise define lazily in
    # whichever Ractor first names it. Int.define_class takes a class
    # variable mutex and module_evals BinData, both main-Ractor-only.
    def seed_bindata_int_classes!
      return if non_main_ractor?

      (8..64).step(8) do |bits|
        ["Uint#{bits}be", "Uint#{bits}le", "Int#{bits}be", "Int#{bits}le"].each do |name|
          BinData.const_get(name)
        end
      end
    end
  end
end

module BinData
  class BaseArgProcessor
    # Same sentinel BinData keeps in a class variable, which a non-main Ractor
    # may not read.
    EMPTY_PARAMS = {}.freeze
    private_constant :EMPTY_PARAMS

    # BinData's #separate_args without the @@empty_hash class variable.
    def separate_args(_obj_class, obj_args)
      args = obj_args.dup
      value = parameters = parent = nil
      if args.length > 1 && args.last.is_a?(BinData::Base)
        parent = args.pop
      end
      parameters = args.pop if args.length.positive? && args.last.is_a?(Hash)
      value = args.pop if args.length.positive?
      parameters ||= EMPTY_PARAMS
      [value, parameters, parent]
    end
  end

  class Base
    remove_method :new if method_defined?(:new, false)

    # Object#clone copies the prototype's singleton class, re-inserting every
    # BinData field accessor and invalidating the method cache on each
    # insertion. Under concurrent Ractors those invalidations become VM-wide
    # scheduling barriers. Record accessors are defined on the class (see
    # DSLMixin#fontisan_dsl_snapshot!), so the hot path has no singleton
    # methods and can use dup. A prototype that still carries singleton
    # methods or plugin modules keeps clone, which preserves its behaviour.
    def new(value = nil, parent = nil)
      obj = singleton_methods.empty? ? dup : clone
      obj.parent = parent if parent
      obj.initialize_instance
      obj.assign(value) if value

      obj
    end

    class << self
      # BinData's lazy arg_processor cache made Ractor-safe: processors are
      # shareable when materialized in the main Ractor, and a non-main Ractor
      # resolves a symbol/nil without writing the class instance variable.
      def arg_processor(name = nil)
        return super unless name.nil?

        if Fontisan::RactorSupport.non_main_ractor?
          case @arg_processor
          when Symbol then BinData.const_get(@arg_processor).new
          when nil then superclass.arg_processor
          else @arg_processor
          end
        else
          return @arg_processor if @arg_processor.is_a?(BinData::BaseArgProcessor)

          @arg_processor =
            case @arg_processor
            when Symbol then Fontisan::RactorSupport.shareable(BinData.const_get(@arg_processor).new)
            else Fontisan::RactorSupport.shareable(superclass.arg_processor)
            end
        end
      end
    end
  end

  class BasePrimitive
    alias __fontisan_original_base_primitive_method_missing method_missing

    # BinData caches a delegated method on the object's class. In a worker
    # that class was created by the main Ractor, so class_eval raises
    # Ractor::IsolationError. Dispatch straight to the snapshot value there.
    def respond_to_missing?(symbol, include_all = false)
      snapshot.respond_to?(symbol, include_all) || super
    end

    def method_missing(symbol, ...)
      if Fontisan::RactorSupport.non_main_ractor?
        child = snapshot
        return child.__send__(symbol, ...) if child.respond_to?(symbol)

        return super
      end

      __fontisan_original_base_primitive_method_missing(symbol, ...)
    end
  end

  class Struct
    private

    # Record field accessors are installed on the class once, in the main
    # Ractor, when BinData first builds a prototype (i.e. after the class body
    # has run, matching the precedence of BinData's singleton accessors).
    # A worker reuses those class methods; only a dynamic Struct (fields
    # supplied at construction, with no class-level accessors) still needs
    # BinData's per-object singleton methods.
    def define_field_accessors
      fields = get_parameter(:fields)

      if !Fontisan::RactorSupport.non_main_ractor? &&
          defined?(BinData::Record) && self.class < BinData::Record &&
          !self.class.method_defined?(:__fontisan_field_accessors_defined?, false)
        install_class_field_accessors(fields)
      end

      fields.each_with_index do |field, index|
        name = field.name_as_sym
        next unless name
        next if self.class.method_defined?(name, false)

        define_field_accessors_for(name, index)
      end
    end

    def install_class_field_accessors(fields)
      fields.each_with_index do |field, index|
        name = field.name_as_sym
        next unless name
        next unless name.to_s.match?(/\A[a-zA-Z_][a-zA-Z0-9_]*\z/)

        # rubocop:disable-next Style/DocumentDynamicEvalDefinition
        self.class.class_eval(<<~RUBY, __FILE__, __LINE__ + 1)
          def #{name}
            instantiate_obj_at(#{index}) if @field_objs[#{index}].nil?
            @field_objs[#{index}]
          end

          def #{name}=(*vals)
            instantiate_obj_at(#{index}) if @field_objs[#{index}].nil?
            @field_objs[#{index}].assign(*vals)
          end

          def #{name}?
            instantiate_obj_at(#{index}) if @field_objs[#{index}].nil?
            include_obj?(@field_objs[#{index}])
          end
        RUBY
      end

      # rubocop:disable-next Style/DocumentDynamicEvalDefinition
      self.class.class_eval(<<~RUBY, __FILE__, __LINE__ + 1)
        def __fontisan_field_accessors_defined?
          true
        end
      RUBY
    end
  end

  class SanitizedFields
    # A copy of this fields container whose array is independent; the field
    # objects are shared (and frozen when the snapshot is made shareable).
    def fontisan_snapshot
      copy = self.class.allocate
      copy.fontisan_copy(@namespace, @hints, raw_fields)
    end

    def fontisan_copy(namespace, hints, fields)
      @namespace = namespace
      @hints = hints
      @fields = fields
      self
    end
  end

  class SanitizedPrototype
    # Frozen snapshots cannot memoize @factory; allocate the factory per
    # instantiation instead. The live (mutable) path keeps BinData's memo.
    def instantiate(value = nil, parent = nil)
      if frozen?
        # A prototype frozen after the main Ractor already parsed with it
        # carries a frozen @factory; never reuse it (BinData's Base#new
        # clones and assigns). Build a fresh unfrozen factory per thread.
        cache = (Thread.current[:__fontisan_bindata_factories__] ||= {}.compare_by_identity)
        factory = (cache[self] ||= if defined?(@obj_class) && @obj_class
                                     @obj_class.new(@obj_params)
                                   else
                                     @factory.dup
                                   end)
        factory.new(value, parent)
      else
        @factory ||= @obj_class.new(@obj_params)
        @factory.new(value, parent)
      end
    end
  end

  module DSLMixin
    alias __fontisan_original_method_missing method_missing

    def method_missing(...)
      result = __fontisan_original_method_missing(...)
      fontisan_dsl_snapshot!
      result
    end

    def respond_to_missing?(name, include_private = false)
      super
    end

    # Refresh the shareable snapshot of this class's DSL state (main Ractor
    # only; class definitions run there, including under autoload).
    def fontisan_dsl_snapshot!
      return if Fontisan::RactorSupport.non_main_ractor?
      return unless @dsl_parser

      @dsl_shareable_snapshot =
        Fontisan::RactorSupport.bindata_dsl_snapshot(@dsl_parser)
    end

    # Runtime accessors: the live parser in the main Ractor, the shareable
    # snapshot in a non-main Ractor (falling back to the superclass snapshot
    # for a class that defines no fields of its own).
    def dsl_params
      if Fontisan::RactorSupport.non_main_ractor?
        snapshot = @dsl_shareable_snapshot
        return snapshot[:dsl_params] if snapshot
        return superclass.dsl_params if superclass.respond_to?(:dsl_params)
      end
      dsl_parser.dsl_params
    end

    def fields
      if Fontisan::RactorSupport.non_main_ractor?
        snapshot = @dsl_shareable_snapshot
        return snapshot[:fields] if snapshot
        return superclass.fields if superclass.respond_to?(:fields)
      end
      dsl_parser.fields
    end
  end

  module AcceptedParametersPlugin
    # BinData's lazy accepted-parameters cache made Ractor-safe. The mutable
    # table is built in the main Ractor; a shareable snapshot is kept beside
    # it for non-main Ractors, refreshed after every class-definition DSL call.
    def accepted_parameters
      if Fontisan::RactorSupport.non_main_ractor?
        return @accepted_parameters_shareable if @accepted_parameters_shareable
        if superclass.respond_to?(:accepted_parameters)
          return superclass.accepted_parameters
        end

        return Fontisan::RactorSupport::EMPTY_ACCEPTED_PARAMETERS
      end

      @accepted_parameters ||= begin
        ancestor = superclass.respond_to?(:accepted_parameters) ? superclass.accepted_parameters : nil
        AcceptedParameters.new(ancestor)
      end
      @accepted_parameters_shareable ||= Fontisan::RactorSupport.accepted_parameters_snapshot(@accepted_parameters)
      @accepted_parameters
    end

    # Class-definition mutators keep the shareable snapshot current.
    # Explicit defs (not define_method): a method defined from a Proc is not
    # callable from a non-main Ractor unless the Proc is shareable.
    def mandatory_parameters(*args)
      return accepted_parameters.mandatory if args.empty?

      result = accepted_parameters.mandatory(*args)
      refresh_shareable_accepted_parameters
      result
    end
    alias mandatory_parameter mandatory_parameters

    def optional_parameters(*args)
      return accepted_parameters.optional if args.empty?

      result = accepted_parameters.optional(*args)
      refresh_shareable_accepted_parameters
      result
    end
    alias optional_parameter optional_parameters

    def default_parameters(*args)
      return accepted_parameters.default if args.empty?

      result = accepted_parameters.default(*args)
      refresh_shareable_accepted_parameters
      result
    end
    alias default_parameter default_parameters

    def mutually_exclusive_parameters(*args)
      return accepted_parameters.mutually_exclusive if args.empty?

      result = accepted_parameters.mutually_exclusive(*args)
      refresh_shareable_accepted_parameters
      result
    end
    alias mutually_exclusive_parameter mutually_exclusive_parameters

    private

    def refresh_shareable_accepted_parameters
      return unless @accepted_parameters

      @accepted_parameters_shareable =
        Fontisan::RactorSupport.accepted_parameters_snapshot(@accepted_parameters)
    end
  end
end

if defined?(Lutaml::Model::RactorSupport)
  # Lutaml's Ractor metadata publication rejects Proc attribute defaults
  # (e.g. `default: -> { [] }`) in shareable_copy even when the class-body
  # lambda itself can be made shareable. Extend it to freeze/shareable Procs;
  # an unshareable implicit collection default falls back to an empty Array.
  module Lutaml
    module Model
      module RactorSupport
        class << self
          alias __fontisan_original_shareable_copy shareable_copy

          def shareable_copy(value)
            if value.is_a?(Proc)
              unless defined?(Ractor) && Ractor.respond_to?(:make_shareable)
                return value
              end
              return value if Ractor.shareable?(value)

              begin
                return Ractor.make_shareable(value)
              rescue StandardError
                return Fontisan::RactorSupport::EMPTY_COLLECTION_DEFAULT
              end
            end
            __fontisan_original_shareable_copy(value)
          end
        end
      end
    end
  end

  # Lutaml's native KV lane caches plans and small-emit gate state in
  # unshareable module ivars; a non-main Ractor uses the Ruby serialization lane.
  module Lutaml
    module Native
      class << self
        alias __fontisan_original_configured_lane configured_lane

        def configured_lane
          return :ruby if Fontisan::RactorSupport.non_main_ractor?

          __fontisan_original_configured_lane
        end
      end
    end
  end

  # Lutaml's compiled-transform cache is a mutable constant; a non-main Ractor
  # compiles a fresh Transform for its call instead of touching the cache.
  module Lutaml
    module Model
      class Transform
        class << self
          alias __fontisan_original_cached_transform cached_transform

          def cached_transform(context, register, mappings = nil)
            return new(context, register, mappings) if Fontisan::RactorSupport.non_main_ractor?

            __fontisan_original_cached_transform(context, register, mappings)
          end
        end
      end
    end
  end

  # Lutaml's register resolution cache is a Concurrent::Map constant; a
  # non-main Ractor computes the resolution without touching it.
  module Lutaml
    module Model
      class Register
        class << self
          alias __fontisan_original_resolve_for_child resolve_for_child

          def resolve_for_child(child_class, parent_register)
            if Fontisan::RactorSupport.non_main_ractor?
              return Fontisan::RactorSupport.lutaml_resolve_for_child(child_class, parent_register)
            end

            __fontisan_original_resolve_for_child(child_class, parent_register)
          end
        end
      end
    end
  end

  # Lutaml's TransformationRegistry singleton holds mutable caches a non-main
  # Ractor may not touch; compile a fresh transformation for the call instead.
  module Lutaml
    module Model
      module Serialize
        module TransformationBuilder
          alias __fontisan_original_transformation_for transformation_for

          def transformation_for(format, register = nil, mapping: nil)
            if Fontisan::RactorSupport.non_main_ractor? && mapping.nil?
              resolved = Lutaml::Model::Register.resolve_for_child(self, register)
              return build_transformation(format, resolved)
            end
            __fontisan_original_transformation_for(format, register, mapping: mapping)
          end
        end
      end
    end
  end

  # Lutaml's Delta baseline epoch lives in a module ivar; a non-main Ractor
  # uses its local copy (a fresh full render) instead of mutating it.
  module Lutaml
    module Model
      module Delta
        class << self
          alias __fontisan_original_delta_epoch epoch

          def epoch
            return 0 if Fontisan::RactorSupport.non_main_ractor?

            __fontisan_original_delta_epoch
          end
        end
      end
    end
  end

  module Lutaml
    module KeyValue
      class Mapping
        alias __fontisan_original_kv_mapping_initialize initialize

        def initialize(format = nil)
          __fontisan_original_kv_mapping_initialize(format)
          @register_mappings = {}
        end

        alias __fontisan_original_mappings_hash mappings_hash

        def mappings_hash(register_id = nil)
          if register_id.nil? || register_id == :default
            @mappings
          else
            @mappings.merge(@register_mappings[register_id] || {})
          end
        end

        alias __fontisan_original_import_model_mappings import_model_mappings

        def import_model_mappings(model, register_id = nil)
          reg_id = register(register_id).id
          @register_mappings[reg_id] ||= {}
          __fontisan_original_import_model_mappings(model, register_id)
        end
      end
    end
  end

  # Lutaml's mapping DSL objects and mapping lookup caches are main-Ractor
  # state; publish a shareable mapping snapshot per model class and rebuild a
  # fresh mapping per worker Ractor.
  module Lutaml
    module Model
      class Mapping
        FontisanRactorWorkerRegister = ::Struct.new(:id) do
          def get_class_without_register(name)
            Object.const_get(name.to_s)
          rescue NameError
            raise Lutaml::Model::UnknownTypeError.new(name, id)
          end
        end

        alias __fontisan_original_model_mapping_initialize initialize

        def initialize
          __fontisan_original_model_mapping_initialize
          @mappings_imported = {}
        end

        alias __fontisan_original_register register

        def register(register_id = nil)
          register_id ||= Lutaml::Model::Config.default_register
          if Fontisan::RactorSupport.non_main_ractor?
            cache = (Ractor.current[:__fontisan_worker_registers__] ||= {})
            return cache[register_id] ||= FontisanRactorWorkerRegister.new(register_id)
          end

          __fontisan_original_register(register_id)
        end
      end

      module Serialize
        module ClassMethods
          # The snapshot is a Marshal blob: Utils.deep_dup keeps live
          # Mapping/Sequence references (the Sequence key of
          # sequence_importable_mappings and options[:sequence]), so making
          # that copy shareable froze the live mapping of every model class
          # defined after fontisan — breaking later deferred imports (e.g.
          # omml's ensure_mappings_imported! raises FrozenError).
          def fontisan_publish_ractor_mappings!
            return unless defined?(Ractor) && Ractor.respond_to?(:make_shareable)
            return if Fontisan::RactorSupport.non_main_ractor?

            snapshot = {}
            (@mappings || {}).each do |format, mapping|
              snapshot[format] = Marshal.dump(mapping).freeze
            rescue StandardError
              next
            end
            @fontisan_ractor_mappings = Ractor.make_shareable(snapshot.freeze)
          rescue StandardError
            nil
          end

          def mappings
            return @mappings unless Fontisan::RactorSupport.non_main_ractor?

            cache = (Ractor.current[:__fontisan_ractor_mappings__] ||= {})
            return cache[self] if cache.key?(self)

            snapshot = @fontisan_ractor_mappings
            cache[self] = if snapshot
                            snapshot.each_with_object({}) do |(format, blob), hash|
                              # rubocop:disable-next Security/MarshalLoad
                              hash[format] = Marshal.load(blob)
                            end
                          else
                            {}
                          end
          end
        end

        module FormatConversion
          alias __fontisan_original_process_mapping process_mapping

          def process_mapping(format, *, &)
            result = __fontisan_original_process_mapping(format, *, &)
            fontisan_publish_ractor_mappings!
            result
          end

          alias __fontisan_original_declare_serialization_mapping declare_serialization_mapping

          def declare_serialization_mapping(format, name, &)
            result = __fontisan_original_declare_serialization_mapping(format, name, &)
            fontisan_publish_ractor_mappings!
            result
          end

          alias __fontisan_original_mappings_for mappings_for

          def mappings_for(format, register = nil)
            unless Fontisan::RactorSupport.non_main_ractor?
              return __fontisan_original_mappings_for(format, register)
            end

            resolved = Lutaml::Model::Register.resolve_for_child(self, register)
            mapping = mappings[format] || default_mappings(format)
            register_id = resolved.respond_to?(:id) ? resolved.id : resolved
            mapping.ensure_mappings_imported!(register_id)
            mapping
          end
        end

        module Initialization
          alias __fontisan_original_publish_ractor_metadata! publish_ractor_metadata!

          def publish_ractor_metadata!
            result = __fontisan_original_publish_ractor_metadata!
            fontisan_publish_ractor_mappings!
            result
          end
        end
      end
    end
  end

  # Lutaml's render skip-plan cache is a mutable constant; a non-main Ractor
  # keeps its own identity-keyed plan table.
  module Lutaml
    module Model
      module RenderPolicy
        def check_skip_logic?(value, rule, context_obj)
          plans =
            if Fontisan::RactorSupport.non_main_ractor?
              Ractor.current[:__fontisan_lutaml_render_skip_plans__] ||=
                {}.compare_by_identity
            else
              SKIP_PLANS
            end
          per_host = (plans[self] ||= {}.compare_by_identity)
          skip_plan = (per_host[rule] ||= [extract_attribute_name(rule), to_value_map(rule)])
          attr_name, to_map = skip_plan

          if value.nil?
            return to_map[:nil] == :omitted
          end
          if Lutaml::Model::Utils.empty?(value)
            return to_map[:empty] == :omitted
          end
          if Lutaml::Model::Utils.uninitialized?(value)
            return to_map[:omitted] == :omitted || to_map[:omitted].nil?
          end
          if (value.is_a?(TrueClass) || value.is_a?(FalseClass)) && to_map[value] &&
              (to_map[value] == :omitted)
            return true
          end

          should_skip_default?(value, rule, context_obj, attr_name)
        end
        private :check_skip_logic?
      end
    end
  end

  # Lutaml's format type serializer registry/cache lives in class state; keep
  # the registry shareable and the cache Ractor-local.
  module Lutaml
    module Model
      module Type
        class Value
          class << self
            def fontisan_prepare_ractor_serializers!
              @format_type_serializers = Fontisan::RactorSupport.shareable(
                @format_type_serializers,
              )
            end

            alias __fontisan_original_format_type_serializer_for format_type_serializer_for

            def format_type_serializer_for(format, type_class)
              unless Fontisan::RactorSupport.non_main_ractor?
                return __fontisan_original_format_type_serializer_for(format, type_class)
              end

              lookup = (Ractor.current[:__fontisan_serializer_lookup_cache__] ||= {})
              per_format = (lookup[format] ||= {}.compare_by_identity)
              return per_format[type_class] if per_format.key?(type_class)

              klass = type_class
              found = nil
              while klass && klass <= Value
                s = @format_type_serializers[[format, klass]]
                if s
                  found = s
                  break
                end

                klass = klass.superclass
              end
              per_format[type_class] = found
              found
            end

            alias __fontisan_original_register_format_type_serializer register_format_type_serializer

            def register_format_type_serializer(format, type_class, to: nil, from: nil) # rubocop:disable Naming/MethodParameterName
              entry = { to: to, from: from }.compact
              key = [format, type_class].freeze
              if Fontisan::RactorSupport.non_main_ractor?
                cache = (Ractor.current[:__fontisan_format_type_serializers__] ||= {})
                cache[key] = entry
              else
                @format_type_serializers = Fontisan::RactorSupport.shareable(
                  @format_type_serializers.merge(key => entry),
                )
              end
              entry
            end
          end
        end
      end
    end
  end
  Lutaml::Model::Type::Value.fontisan_prepare_ractor_serializers!

  # The adapter deprecation table holds mutable array keys; a non-main Ractor
  # skips the one-time deprecation warning (the resolver state is Ractor-local).
  module Lutaml
    module Model
      class AdapterResolver
        class << self
          alias __fontisan_original_warn_deprecated_adapter warn_deprecated_adapter

          def warn_deprecated_adapter(format, type_name)
            return if Fontisan::RactorSupport.non_main_ractor?

            __fontisan_original_warn_deprecated_adapter(format, type_name)
          end
        end
      end
    end
  end

  # Lutaml's yeptris adapter availability probe memoizes into a class ivar;
  # a non-main Ractor probes locally instead.
  begin
    require "lutaml/json/adapter/yeptris_adapter"
    require "lutaml/yaml/adapter/yeptris_adapter"
  rescue LoadError
    nil
  end
  module Lutaml
    module Json
      module Adapter
        class YeptrisAdapter
          class << self
            alias __fontisan_original_native_ready? native_ready?

            def native_ready?
              return __fontisan_original_native_ready? unless Fontisan::RactorSupport.non_main_ractor?

              begin
                ::Yeptris::JSON.load('{"native_probe": 1}')
                true
              rescue StandardError
                false
              end
            end
            private :native_ready?
          end
        end
      end
    end

    module Yaml
      module Adapter
        class YeptrisAdapter
          class << self
            alias __fontisan_original_native_ready? native_ready?

            def native_ready?
              return __fontisan_original_native_ready? unless Fontisan::RactorSupport.non_main_ractor?

              begin
                ::Yeptris::YAML.load("native_probe: 1")
                true
              rescue StandardError
                false
              end
            end
            private :native_ready?
          end
        end
      end
    end
  end

end

Fontisan::RactorSupport.seed_bindata_dsl_snapshots!
Fontisan::RactorSupport.seed_bindata_int_classes!

# rubocop:enable Style/OneClassPerFile
