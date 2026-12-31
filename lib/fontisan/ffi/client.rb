# frozen_string_literal: true

require "ffi"

module Fontisan
  module Ffi
    # One loaded copy of the cdylib: the C structs of fontisan.h (ABI 2) and
    # the three exported functions. Only this file requires the optional `ffi`
    # gem, and only {Fontisan::Ffi} requires this file.
    class Client
      MAGIC = 0x4E415346 # "FSAN"
      ABI_VERSION = 3

      OK = 0
      INVALID_ARG = 7
      READ_FAILED = 9
      UNSUPPORTED = 10

      # The result block of one call; its pointers die with {#close}.
      Reply = Struct.new(:status, :payload, :message, :kind)

      class Header < FFI::Struct
        layout :magic, :uint32, :abi_version, :uint32, :struct_size, :uint32,
               :reserved, :uint32
      end

      class Request < FFI::Struct
        layout :header, Header, :op, :uint32, :flags, :uint32,
               :input, :pointer, :input_len, :size_t
      end

      class ErrorRow < FFI::Struct
        layout :code, :int32, :message, :pointer, :message_len, :size_t
      end

      class Result < FFI::Struct
        layout :header, Header, :status, :int32, :error, ErrorRow,
               :payload, :pointer, :payload_len, :size_t,
               :error_kind, :int32, :reserved, :int32
      end

      # Loads +path+ and binds its symbols.
      #
      # @return [Module] an FFI::Library with the exported functions attached
      def self.bind(path)
        Module.new do
          extend FFI::Library

          ffi_lib path
          attach_function :fontisan_abi_version, [], :uint32
          attach_function :fontisan_call, %i[pointer pointer], :int32
          attach_function :fontisan_result_free, [:pointer], :void
          attach_function :fontisan_cdylib_engine_rev, [], :string
        end
      end

      # @raise [LoadError] when the library or one of its symbols is missing; a
      #   library from before the engine-rev symbol existed is stale, so it too
      # @raise [Fontisan::Ffi::AbiMismatch] when it speaks another ABI version
      #   or was built from another engine rev than {Fontisan::Native::ENGINE_REV}
      def initialize(path)
        @binding = self.class.bind(path)
        found = @binding.fontisan_abi_version
        raise AbiMismatch, "#{path} speaks ABI #{found}, this gem expects #{ABI_VERSION}" unless found == ABI_VERSION

        rev = @binding.fontisan_cdylib_engine_rev
        return if rev == Fontisan::Native::ENGINE_REV

        raise AbiMismatch, "#{path} was built from engine #{rev}, this gem expects #{Fontisan::Native::ENGINE_REV}"
      rescue FFI::NotFoundError => e
        raise LoadError, e.message
      end

      # Run one operation.
      #
      # @param operation [Integer] a FONTISAN_OP_* number
      # @param input [String] the request bytes
      # @param flags [Integer]
      # @return [Reply]
      def call(operation, input, flags = 0)
        input = input.b
        owned = []
        begin
          buffer = pin(FFI::MemoryPointer.new(:uint8, [input.bytesize, 1].max), owned)
          buffer.put_bytes(0, input)
          out = pin(FFI::MemoryPointer.new(:pointer), owned)
          memory = pin(FFI::MemoryPointer.new(:uint8, Request.size), owned)
          request = request(Request.new(memory), operation, flags, buffer, input.bytesize)
          @binding.fontisan_call(request, out)
          read_result(out.read_pointer)
        ensure
          owned.each(&:free)
        end
      end

      private

      # Takes ownership of +pointer+'s native memory: the VM's finalizer must
      # not free it while the engine may still be reading it. JRuby's JIT
      # drops a local that is dead at the native call's safepoint, so a GC
      # there could otherwise free the request, the input buffer or the out
      # slot mid-call (fontisan#214). The caller frees it after the call.
      def pin(pointer, owned)
        pointer.autorelease = false
        owned << pointer
        pointer
      end

      def request(req, operation, flags, buffer, length)
        req[:header][:magic] = MAGIC
        req[:header][:abi_version] = ABI_VERSION
        req[:header][:struct_size] = Request.size
        req[:header][:reserved] = 0
        req[:op] = operation
        req[:flags] = flags
        req[:input] = buffer
        req[:input_len] = length
        req
      end

      def read_result(pointer)
        raise Fontisan::Error, "fontisan_call returned no result block" if pointer.null?

        result = Result.new(pointer)
        check_result_header(result)
        Reply.new(result[:status], bytes(result[:payload], result[:payload_len]),
                  bytes(result[:error][:message], result[:error][:message_len])
                    .force_encoding(Encoding::UTF_8),
                  result[:error_kind])
      ensure
        @binding.fontisan_result_free(pointer) unless pointer.null?
      end

      # The result block is engine memory: verify the header the engine wrote
      # before trusting its pointers and lengths.
      def check_result_header(result)
        header = result[:header]
        valid = header[:magic] == MAGIC &&
          header[:abi_version] == ABI_VERSION &&
          header[:struct_size] == Result.size
        raise Fontisan::Error, "fontisan_call returned a malformed result block" unless valid
      end

      def bytes(pointer, length)
        return "".b if pointer.null? || length.zero?

        pointer.read_bytes(length)
      end
    end
  end
end
