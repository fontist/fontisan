# frozen_string_literal: true

module Fontisan
  module Hints
    # Bounded static verifier for TrueType hinting bytecode.
    #
    # Decodes `fpgm`, `prep` and per-glyph instruction streams, validates
    # opcode/operand encodings, follows control flow within instruction
    # boundaries, checks FDEF/IDEF/function usage, CVT indices and abstract
    # stack depth against `maxp.maxStackElements`.
    #
    # Execution is never unbounded: every entry point runs against an
    # instruction/step cap, a call-depth cap and a LOOPCALL bound. A program
    # that exceeds a cap produces a structured finding and stops; malformed
    # data produces findings instead of raising.
    class BytecodeVerifier
      # A structured verification issue.
      Finding = Struct.new(:severity, :message, :location, keyword_init: true)

      # Decoded bytecode instruction.
      Instruction = Struct.new(:offset, :byte_length, :opcode, :name, :operands,
                               :pops, :pushes, :push, keyword_init: true) do
        def push?
          push
        end
      end

      # One decoded program (fpgm, prep or a glyph instruction stream).
      Program = Struct.new(:id, :name, :kind, :bytes, :instructions,
                           :by_offset, :if_matches, :else_matches,
                           :def_end_by_idx, :regions, keyword_init: true)

      # A control-flow region: the top level of fpgm/prep, a function body,
      # or a complete prep/glyph program.
      Region = Struct.new(:label, :start_idx, :end_idx, :indices,
                          keyword_init: true) do
        def include?(index)
          if indices
            indices.include?(index)
          else
            index >= start_idx && index <= end_idx
          end
        end
      end

      # A defined FDEF/IDEF body.
      Definition = Struct.new(:kind, :id, :program, :start_idx, :end_idx,
                              :region, keyword_init: true)

      # A suspended CALL/LOOPCALL frame.
      Frame = Struct.new(:program, :ip, :region, :func_id, :remaining,
                         :unknown_after, :kind, :idef_region, :loopcall,
                         :loop_entry_depth, keyword_init: true)

      # Abstract interpreter state.
      State = Struct.new(:program, :ip, :region, :stack, :loop, :frames,
                         :overflow_reported, :stopped, :storage,
                         keyword_init: true)

      MAX_STEPS = 20_000
      MAX_CALL_DEPTH = 32
      MAX_LOOPCALL = 1024
      MAX_FINDINGS = 500

      # TrueType instruction set: [base opcode, variant count, name,
      # pops, pushes]. Counts are the fixed operand counts from the
      # TrueType instruction set; loop- and delta-dependent instructions are
      # handled specially by the interpreter.
      # rubocop:disable-next Style/MutableConstant
      OPCODE_SPECS = [
        [0x00, 2, "SVTCA", 0, 0],
        [0x02, 2, "SPVTCA", 0, 0],
        [0x04, 2, "SFVTCA", 0, 0],
        [0x06, 2, "SPVTL", 2, 0],
        [0x08, 2, "SFVTL", 2, 0],
        [0x0A, 1, "SPVFS", 2, 0],
        [0x0B, 1, "SFVFS", 2, 0],
        [0x0C, 1, "GPV", 0, 2],
        [0x0D, 1, "GFV", 0, 2],
        [0x0E, 1, "SFVTPV", 0, 0],
        [0x0F, 1, "ISECT", 5, 0],
        [0x10, 1, "SRP0", 1, 0],
        [0x11, 1, "SRP1", 1, 0],
        [0x12, 1, "SRP2", 1, 0],
        [0x13, 1, "SZP0", 1, 0],
        [0x14, 1, "SZP1", 1, 0],
        [0x15, 1, "SZP2", 1, 0],
        [0x16, 1, "SZPS", 1, 0],
        [0x17, 1, "SLOOP", 1, 0],
        [0x18, 1, "RTG", 0, 0],
        [0x19, 1, "RTHG", 0, 0],
        [0x1A, 1, "SMD", 1, 0],
        [0x1B, 1, "ELSE", 0, 0],
        [0x1C, 1, "JMPR", 1, 0],
        [0x1D, 1, "SCVTCI", 1, 0],
        [0x1E, 1, "SSWCI", 1, 0],
        [0x1F, 1, "SSW", 1, 0],
        [0x20, 1, "DUP", 1, 2],
        [0x21, 1, "POP", 1, 0],
        [0x22, 1, "CLEAR", 0, 0],
        [0x23, 1, "SWAP", 2, 2],
        [0x24, 1, "DEPTH", 0, 1],
        [0x25, 1, "CINDEX", 1, 1],
        [0x26, 1, "MINDEX", 1, 0],
        [0x27, 1, "ALIGNPTS", 2, 0],
        [0x29, 1, "UTP", 1, 0],
        [0x2A, 1, "LOOPCALL", 2, 0],
        [0x2B, 1, "CALL", 1, 0],
        [0x2C, 1, "FDEF", 1, 0],
        [0x2D, 1, "ENDF", 0, 0],
        [0x2E, 2, "MDAP", 1, 0],
        [0x30, 2, "IUP", 0, 0],
        [0x32, 2, "SHP", 0, 0],
        [0x34, 2, "SHC", 1, 0],
        [0x36, 2, "SHZ", 1, 0],
        [0x38, 1, "SHPIX", 1, 0],
        [0x39, 1, "IP", 0, 0],
        [0x3A, 2, "MSIRP", 2, 0],
        [0x3C, 1, "ALIGNRP", 0, 0],
        [0x3D, 1, "RTDG", 0, 0],
        [0x3E, 2, "MIAP", 2, 0],
        [0x42, 1, "WS", 2, 0],
        [0x43, 1, "RS", 1, 1],
        [0x44, 1, "WCVTP", 2, 0],
        [0x45, 1, "RCVT", 1, 1],
        [0x46, 2, "GC", 1, 1],
        [0x48, 1, "SCFS", 2, 0],
        [0x49, 2, "MD", 2, 1],
        [0x4B, 1, "MPPEM", 0, 1],
        [0x4C, 1, "MPS", 0, 1],
        [0x4D, 1, "FLIPON", 0, 0],
        [0x4E, 1, "FLIPOFF", 0, 0],
        [0x4F, 1, "DEBUG", 1, 0],
        [0x50, 1, "LT", 2, 1],
        [0x51, 1, "LTEQ", 2, 1],
        [0x52, 1, "GT", 2, 1],
        [0x53, 1, "GTEQ", 2, 1],
        [0x54, 1, "EQ", 2, 1],
        [0x55, 1, "NEQ", 2, 1],
        [0x56, 1, "ODD", 1, 1],
        [0x57, 1, "EVEN", 1, 1],
        [0x58, 1, "IF", 1, 0],
        [0x59, 1, "EIF", 0, 0],
        [0x5A, 1, "AND", 2, 1],
        [0x5B, 1, "OR", 2, 1],
        [0x5C, 1, "NOT", 1, 1],
        [0x5D, 1, "DELTAP1", 1, 0],
        [0x5E, 1, "SDB", 1, 0],
        [0x5F, 1, "SDS", 1, 0],
        [0x60, 1, "ADD", 2, 1],
        [0x61, 1, "SUB", 2, 1],
        [0x62, 1, "DIV", 2, 1],
        [0x63, 1, "MUL", 2, 1],
        [0x64, 1, "ABS", 1, 1],
        [0x65, 1, "NEG", 1, 1],
        [0x66, 1, "FLOOR", 1, 1],
        [0x67, 1, "CEILING", 1, 1],
        [0x68, 4, "ROUND", 1, 1],
        [0x6C, 4, "NROUND", 1, 1],
        [0x70, 1, "WCVTF", 2, 0],
        [0x71, 1, "DELTAP2", 1, 0],
        [0x72, 1, "DELTAP3", 1, 0],
        [0x73, 1, "DELTAC1", 1, 0],
        [0x74, 1, "DELTAC2", 1, 0],
        [0x75, 1, "DELTAC3", 1, 0],
        [0x76, 1, "SROUND", 1, 0],
        [0x77, 1, "S45ROUND", 1, 0],
        [0x78, 1, "JROT", 2, 0],
        [0x79, 1, "JROF", 2, 0],
        [0x7A, 1, "ROFF", 0, 0],
        [0x7C, 1, "RUTG", 0, 0],
        [0x7D, 1, "RDTG", 0, 0],
        [0x7E, 1, "SANGW", 1, 0],
        [0x7F, 1, "AA", 1, 0],
        [0x80, 1, "FLIPPT", 0, 0],
        [0x81, 1, "FLIPRGON", 2, 0],
        [0x82, 1, "FLIPRGOFF", 2, 0],
        [0x85, 1, "SCANCTRL", 1, 0],
        [0x86, 2, "SDPVTL", 2, 0],
        [0x88, 1, "GETINFO", 1, 1],
        [0x89, 1, "IDEF", 1, 0],
        [0x8A, 1, "ROLL", 3, 3],
        [0x8B, 1, "MAX", 2, 1],
        [0x8C, 1, "MIN", 2, 1],
        [0x8D, 1, "SCANTYPE", 1, 0],
        [0x8E, 1, "INSTCTRL", 2, 0],
        [0x91, 1, "GETVARIATION", 0, 0],
        [0xC0, 32, "MDRP", 1, 0],
        [0xE0, 32, "MIRP", 2, 0],
      ].freeze

      OPCODES = Fontisan::RactorSupport.shareable(
        OPCODE_SPECS.each_with_object({}) do |(base, count, name, pops, pushes), table|
          count.times do |i|
            table[base + i] = [name, pops, pushes].freeze
          end
        end.freeze,
      ).freeze

      LOOP_POP_OPS = %w[SHP ALIGNRP IP FLIPPT].freeze
      DELTA_OPS = %w[DELTAP1 DELTAP2 DELTAP3 DELTAC1 DELTAC2 DELTAC3].freeze

      attr_reader :findings

      # @param max_stack [Integer, nil] maxp.maxStackElements (nil to skip)
      # @param cvt_count [Integer] number of entries in the cvt table
      # @param max_zones [Integer, nil] maxp.maxZones (nil to skip)
      # @param max_function_defs [Integer, nil] maxp.maxFunctionDefs
      # @param max_instruction_defs [Integer, nil] maxp.maxInstructionDefs
      # @param axis_count [Integer] fvar axis count for GETVARIATION
      # @param limits [Hash] :steps, :call_depth, :loopcall overrides
      def initialize(max_stack: nil, cvt_count: 0, max_zones: nil,
                     max_function_defs: nil, max_instruction_defs: nil,
                     axis_count: 0, limits: {})
        @max_stack = max_stack
        @cvt_count = cvt_count.to_i
        @max_zones = max_zones
        @max_function_defs = max_function_defs
        @max_instruction_defs = max_instruction_defs
        @axis_count = axis_count.to_i
        @limits = {
          steps: MAX_STEPS,
          call_depth: MAX_CALL_DEPTH,
          loopcall: MAX_LOOPCALL,
        }.merge(limits)

        @findings = []
        @finding_keys = {}
        @programs = []
        @next_program_id = 0
        @functions = {}
        @idefs = {}
      end

      # Verify a full set of TrueType hinting programs.
      #
      # @param fpgm [String, nil] fpgm table bytes
      # @param prep [String, nil] prep table bytes
      # @param glyphs [Array<Hash>] { glyph_id:, instructions: }
      # @return [Array<Finding>]
      def verify(fpgm: nil, prep: nil, glyphs: [])
        reset_findings!
        @programs = []
        @next_program_id = 0
        @functions = {}
        @idefs = {}

        fpgm_program = build_program(fpgm, "fpgm", :fpgm) if fpgm
        prep_program = build_program(prep, "prep", :prep) if prep
        glyph_programs = Array(glyphs).filter_map do |entry|
          bytes = entry[:instructions]
          next if bytes.nil? || bytes.empty?

          build_program(bytes, "glyf[#{entry[:glyph_id]}]", :glyph)
        end

        [fpgm_program, prep_program].compact.each { |program| collect_definitions(program) }
        glyph_programs.each { |program| prepare_glyph_program(program) }
        validate_unknown_opcodes
        @programs.each do |program|
          validate_structure(program)
          static_jump_checks(program)
        end
        validate_maxp_limits

        execute_program_entry(fpgm_program, fpgm_program&.regions&.first) if fpgm_program
        execute_program_entry(prep_program, prep_program&.regions&.first) if prep_program
        glyph_programs.each do |program|
          execute_program_entry(program, program.regions.first)
        end

        @findings
      end

      private

      # ----------------------------------------------------------------
      # Decoding
      # ----------------------------------------------------------------

      def reset_findings!
        @findings = []
        @finding_keys = {}
      end

      def build_program(bytes, name, kind)
        program = Program.new(
          id: @next_program_id,
          name: name,
          kind: kind,
          bytes: bytes.to_s.b,
          instructions: [],
          by_offset: {},
          if_matches: {},
          else_matches: {},
          def_end_by_idx: {},
          regions: [],
        )
        @next_program_id += 1
        decode_program(program)
        @programs << program
        program
      end

      def decode_program(program)
        bytes = program.bytes
        len = bytes.bytesize
        pos = 0
        while pos < len
          opcode = bytes.getbyte(pos)
          instruction = decode_instruction(bytes, pos, opcode, program)
          break unless instruction

          program.by_offset[instruction.offset] = program.instructions.length
          program.instructions << instruction
          pos += instruction.byte_length
        end
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity
      def decode_instruction(bytes, pos, opcode, program)
        bytes.bytesize
        loc = location(program, pos)
        if [0x40, 0x41].include?(opcode)
          return decode_npush(bytes, pos, opcode, loc)
        elsif opcode.between?(0xB0, 0xB7)
          return decode_pushb(bytes, pos, opcode, loc)
        elsif opcode.between?(0xB8, 0xBF)
          return decode_pushw(bytes, pos, opcode, loc)
        end

        spec = OPCODES[opcode]
        if spec
          name, pops, pushes = spec
          Instruction.new(offset: pos, byte_length: 1, opcode: opcode,
                          name: name, operands: [], pops: pops,
                          pushes: pushes, push: false)
        else
          Instruction.new(offset: pos, byte_length: 1, opcode: opcode,
                          name: nil, operands: [], pops: 0, pushes: 0,
                          push: false)
        end
      end

      def decode_npush(bytes, pos, opcode, loc)
        name = opcode == 0x40 ? "NPUSHB" : "NPUSHW"
        if pos + 2 > bytes.bytesize
          add_finding(:error, "truncated #{name}: missing count byte", loc)
          return nil
        end
        count = bytes.getbyte(pos + 1)
        data_size = opcode == 0x40 ? count : count * 2
        if pos + 2 + data_size > bytes.bytesize
          add_finding(:error,
                      "truncated #{name}: expected #{data_size} data byte(s), " \
                      "got #{bytes.bytesize - pos - 2}", loc)
          return nil
        end
        raw = bytes.byteslice(pos + 2, data_size)
        values = opcode == 0x40 ? raw.bytes : raw.unpack("s>*")
        Instruction.new(offset: pos, byte_length: 2 + data_size, opcode: opcode,
                        name: name, operands: values, pops: 0,
                        pushes: count, push: true)
      end

      def decode_pushb(bytes, pos, opcode, loc)
        count = opcode - 0xB0 + 1
        if pos + 1 + count > bytes.bytesize
          add_finding(:error,
                      "truncated PUSHB[#{count - 1}]: expected #{count} " \
                      "data byte(s), got #{bytes.bytesize - pos - 1}", loc)
          return nil
        end
        values = bytes.byteslice(pos + 1, count).bytes
        Instruction.new(offset: pos, byte_length: 1 + count, opcode: opcode,
                        name: "PUSHB[#{count - 1}]", operands: values,
                        pops: 0, pushes: count, push: true)
      end

      def decode_pushw(bytes, pos, opcode, loc)
        count = opcode - 0xB8 + 1
        data_size = count * 2
        if pos + 1 + data_size > bytes.bytesize
          add_finding(:error,
                      "truncated PUSHW[#{count - 1}]: expected #{data_size} " \
                      "data byte(s), got #{bytes.bytesize - pos - 1}", loc)
          return nil
        end
        raw = bytes.byteslice(pos + 1, data_size)
        values = raw.unpack("s>*")
        Instruction.new(offset: pos, byte_length: 1 + data_size, opcode: opcode,
                        name: "PUSHW[#{count - 1}]", operands: values,
                        pops: 0, pushes: count, push: true)
      end

      # ----------------------------------------------------------------
      # Structure: FDEF/IDEF bodies and IF/ELSE/EIF nesting
      # ----------------------------------------------------------------

      # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity, Metrics/AbcSize
      def collect_definitions(program)
        instructions = program.instructions
        top_members = {}
        static_stack = []
        program.regions << Region.new(
          label: "#{program.name} top level",
          start_idx: 0,
          end_idx: instructions.length - 1,
          indices: top_members,
        )
        idx = 0
        while idx < instructions.length
          ins = instructions[idx]
          if %w[FDEF IDEF].include?(ins.name)
            end_idx = find_definition_end(instructions, idx)
            if end_idx.nil?
              add_finding(:error, "unterminated #{ins.name}",
                          location(program, ins.offset))
              idx += 1
              next
            end
            id = infer_definition_id(static_stack, instructions, idx)
            static_stack.pop
            body_start = idx + 1
            body_region = Region.new(
              label: "#{program.name} function #{id || '?'}",
              start_idx: body_start, end_idx: end_idx
            )
            program.def_end_by_idx[idx] = end_idx
            validate_definition_body(program, body_start, end_idx)
            program.regions << body_region
            if ins.name == "FDEF"
              register_fdef(program, id, body_start, end_idx, body_region,
                            ins.offset)
            else
              register_idef(program, id, body_start, end_idx, body_region,
                            ins.offset)
            end
            idx = end_idx + 1
            next
          elsif ins.name == "ENDF"
            add_finding(:error, "ENDF without matching FDEF/IDEF",
                        location(program, ins.offset))
          else
            top_members[idx] = true
            apply_declaration_effect(static_stack, ins)
          end
          idx += 1
        end
      end

      def prepare_glyph_program(program)
        program.regions << Region.new(
          label: program.name,
          start_idx: 0,
          end_idx: program.instructions.length - 1,
        )
        program.instructions.each do |ins|
          next unless %w[FDEF IDEF ENDF].include?(ins.name)

          message = if ins.name == "ENDF"
                      "ENDF without matching FDEF/IDEF"
                    else
                      "#{ins.name} is not allowed in glyph instructions"
                    end
          add_finding(:error, message, location(program, ins.offset))
        end
      end

      def find_definition_end(instructions, start_idx)
        idx = start_idx + 1
        while idx < instructions.length
          name = instructions[idx].name
          return nil if %w[FDEF IDEF].include?(name)

          return idx if name == "ENDF"

          idx += 1
        end
        nil
      end

      def infer_definition_id(static_stack, instructions, idx)
        id = static_stack.last
        return id if id.is_a?(Integer)

        prev = idx.positive? ? instructions[idx - 1] : nil
        if prev&.push? && prev.operands&.any?
          prev.operands.last
        end
      end

      def validate_definition_body(program, start_idx, end_idx)
        (start_idx...end_idx).each do |idx|
          name = program.instructions[idx].name
          next unless %w[FDEF IDEF].include?(name)

          add_finding(:error, "nested #{name} is not allowed inside a function",
                      location(program, program.instructions[idx].offset))
        end
      end

      def register_fdef(program, id, start_idx, end_idx, region, offset)
        if id.is_a?(Integer)
          @functions[id] = Definition.new(
            kind: :fdef, id: id, program: program,
            start_idx: start_idx, end_idx: end_idx, region: region
          )
        else
          add_finding(:warning, "FDEF function number is not statically known",
                      location(program, offset))
          region.label = "#{program.name} function ?"
        end
        region.label = "#{program.name} function #{id}" if id.is_a?(Integer)
      end

      def register_idef(program, id, start_idx, end_idx, region, offset)
        unless id.is_a?(Integer) && id.between?(0, 255)
          add_finding(:error,
                      "IDEF instruction number #{id.inspect} is not a valid opcode",
                      location(program, offset))
          return
        end
        @idefs[id] = Definition.new(
          kind: :idef, id: id, program: program,
          start_idx: start_idx, end_idx: end_idx, region: region
        )
        region.label = "#{program.name} idef #{format('0x%02X', id)}"
      end

      # Minimal top-level stack simulation used only to resolve FDEF/IDEF
      # numbers from the usual `PUSHB[n] FDEF` pattern.
      def apply_declaration_effect(stack, ins)
        if ins.push?
          stack.concat(ins.operands)
          return
        end
        case ins.name
        when "CLEAR"
          stack.clear
        when "DUP"
          stack << stack.last if stack.any?
        when "POP"
          stack.pop
        when "SWAP"
          stack[-1], stack[-2] = stack[-2], stack[-1] if stack.length >= 2
        when "CINDEX", "MINDEX"
          k = stack.pop
          if k.is_a?(Integer) && k.positive? && k <= stack.length
            value = stack[-k]
            stack << value if ins.name == "CINDEX"
          end
        when "DEPTH"
          stack << stack.length
        else
          ins.pops.to_i.times { stack.pop }
          ins.pushes.to_i.times { stack << :unknown }
        end
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity
      def validate_unknown_opcodes
        @programs.each do |program|
          program.instructions.each do |ins|
            next unless ins.name.nil?
            next if @idefs.key?(ins.opcode)

            add_finding(:error,
                        "unknown opcode 0x#{format('%02X', ins.opcode)}",
                        location(program, ins.offset))
          end
        end
      end

      def validate_structure(program)
        validate_region_structure(program, program.regions.first)
        program.regions.drop(1).each do |region|
          validate_region_structure(program, region)
        end
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity, Metrics/AbcSize
      def validate_region_structure(program, region)
        open_ifs = []
        region_indices = if region.indices
                           region.indices.keys.sort
                         else
                           (region.start_idx..region.end_idx).to_a
                         end
        region_indices.each do |idx|
          ins = program.instructions[idx]
          next unless ins

          case ins.name
          when "IF"
            open_ifs << { if_idx: idx, else_idx: nil }
          when "ELSE"
            if open_ifs.empty?
              add_finding(:error, "ELSE without matching IF",
                          location(program, ins.offset))
            elsif open_ifs.last[:else_idx]
              add_finding(:error, "duplicate ELSE for IF",
                          location(program, ins.offset))
            else
              open_ifs.last[:else_idx] = idx
            end
          when "EIF"
            if open_ifs.empty?
              add_finding(:error, "EIF without matching IF",
                          location(program, ins.offset))
            else
              ctx = open_ifs.pop
              program.if_matches[ctx[:if_idx]] = {
                else_idx: ctx[:else_idx], eif_idx: idx
              }
              if ctx[:else_idx]
                program.else_matches[ctx[:else_idx]] = idx
              end
            end
          end
        end
        open_ifs.each do |ctx|
          add_finding(:error, "unterminated IF",
                      location(program, program.instructions[ctx[:if_idx]].offset))
        end
      end

      def validate_maxp_limits
        if @max_zones && !(@max_zones.is_a?(Integer) && @max_zones.between?(1, 2))
          add_finding(:warning,
                      "maxp.maxZones is #{@max_zones} but must be 1 or 2",
                      "maxp.max_zones")
        end
        if @max_function_defs && @functions.size > @max_function_defs
          add_finding(:warning,
                      "#{@functions.size} FDEF definitions exceed " \
                      "maxp.maxFunctionDefs (#{@max_function_defs})",
                      "maxp.max_function_defs")
        end
        return unless @max_instruction_defs && @idefs.size > @max_instruction_defs

        add_finding(:warning,
                    "#{@idefs.size} IDEF definitions exceed " \
                    "maxp.maxInstructionDefs (#{@max_instruction_defs})",
                    "maxp.max_instruction_defs")
      end

      # ----------------------------------------------------------------
      # Static jump-target validation over every instruction (including
      # paths the abstract interpreter may not reach).
      # ----------------------------------------------------------------

      def static_jump_checks(program)
        program.regions.each do |region|
          stack = []
          region_indices = if region.indices
                             region.indices.keys.sort
                           else
                             (region.start_idx..region.end_idx).to_a
                           end
          region_indices.each do |idx|
            ins = program.instructions[idx]
            next unless ins

            if ins.name.nil?
              stack.clear
              next
            end
            check_static_jump(program, region, ins, stack)
            apply_declaration_effect(stack, ins)
          end
        end
      end

      def check_static_jump(program, region, ins, stack)
        return unless %w[JMPR JROT JROF].include?(ins.name)

        offset = if ins.name == "JMPR"
                   stack.last
                 else
                   stack[-2]
                 end
        return unless offset.is_a?(Integer)

        validate_jump_target(program, region, ins, offset)
      end

      # ----------------------------------------------------------------
      # Execution
      # ----------------------------------------------------------------

      def execute_program_entry(program, region)
        return unless program && region

        root = State.new(
          program: program,
          ip: region.indices ? region.indices.keys.min : region.start_idx,
          region: region,
          stack: [],
          loop: 1,
          frames: [],
          overflow_reported: false,
          stopped: false,
          storage: {},
        )
        return if root.ip.nil?

        run_states(root)
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity, Metrics/AbcSize
      def run_states(root)
        states = [root]
        visited = {}
        steps = @limits[:steps]
        limit_hit = false
        node_count = 0
        until states.empty?
          state = states.pop
          until state.stopped
            if steps <= 0 || node_count >= @limits[:steps] * 4
              limit_hit = true
              state.stopped = true
              break
            end
            break if state.ip.nil? || state.ip >= state.program.instructions.length

            key = state_key(state)
            if visited[key]
              state.stopped = true
              break
            end
            visited[key] = true
            steps -= 1
            node_count += 1
            ins = state.program.instructions[state.ip]
            status = execute_instruction(state, ins, states)
            state.stopped = true if status == :stop
          end
        end
        return unless limit_hit

        add_finding(:warning,
                    "analysis step limit (#{@limits[:steps]}) reached; " \
                    "possible unbounded or overly complex control flow",
                    root.program.name)
      end

      def state_key(state)
        frames = state.frames.map do |f|
          [f.program.id, f.ip, f.remaining, f.func_id, f.unknown_after]
        end
        stack_key = state.stack.nil? ? :unknown : state.stack.length
        [state.program.id, state.ip, state.region.label, frames,
         state.loop, stack_key]
      end

      def fork_state(state)
        State.new(
          program: state.program,
          ip: state.ip,
          region: state.region,
          stack: state.stack&.dup,
          loop: state.loop,
          frames: state.frames.map(&:dup),
          overflow_reported: state.overflow_reported,
          stopped: false,
          storage: state.storage.dup,
        )
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity, Metrics/AbcSize
      def execute_instruction(state, ins, states)
        if ins.name.nil?
          return execute_idef(state, @idefs[ins.opcode]) if @idefs.key?(ins.opcode)

          state.stopped = true
          return :stop
        end

        case ins.name
        when "NPUSHB", "NPUSHW", /\APUSHB/, /\APUSHW/
          push_values(state, ins.operands, ins)
          state.ip += 1
        when "SHP", "ALIGNRP", "IP", "FLIPPT"
          return handle_loop_pop(state, ins, 0)
        when "SHPIX"
          return handle_loop_pop(state, ins, 1)
        when "DELTAP1", "DELTAP2", "DELTAP3", "DELTAC1", "DELTAC2", "DELTAC3"
          return handle_delta(state, ins)
        when "CLEAR"
          state.stack = []
          state.ip += 1
        when "DUP", "SWAP", "ROLL", "POP", "CINDEX", "MINDEX", "DEPTH"
          handle_stack_op(state, ins)
          state.ip += 1
        when "SLOOP"
          handle_sloop(state, ins)
          state.ip += 1
        when "JMPR"
          return handle_jmpr(state, ins)
        when "JROT", "JROF"
          return handle_jrot(state, ins, states)
        when "IF"
          return handle_if(state, ins, states)
        when "ELSE"
          eif = state.program.else_matches[state.ip]
          state.ip = eif ? eif + 1 : state.ip + 1
        when "EIF"
          state.ip += 1
        when "CALL"
          handle_call(state, ins)
        when "LOOPCALL"
          handle_loopcall(state, ins)
        when "FDEF", "IDEF"
          handle_definition_marker(state, ins)
        when "ENDF"
          return handle_endf(state, ins)
        when "RCVT"
          handle_rcvt(state, ins)
          state.ip += 1
        when "WCVTP", "WCVTF"
          handle_wcvt(state, ins)
          state.ip += 1
        when "RS"
          handle_rs(state, ins)
          state.ip += 1
        when "WS"
          handle_ws(state, ins)
          state.ip += 1
        when "MIAP"
          handle_miap(state, ins)
          state.ip += 1
        when "GETVARIATION"
          push_values(state, Array.new(@axis_count, :unknown), ins)
          state.ip += 1
        else
          handle_generic(state, ins)
          state.ip += 1
        end
        :continue
      end

      def execute_idef(state, definition)
        return :stop unless definition

        if state.frames.length >= @limits[:call_depth]
          add_finding(:warning,
                      "function call depth limit (#{@limits[:call_depth]}) exceeded",
                      location(state.program,
                               state.program.instructions[state.ip].offset))
          return :stop
        end
        state.frames << Frame.new(
          program: state.program, ip: state.ip + 1, region: state.region,
          func_id: nil, remaining: 0, unknown_after: false,
          kind: :idef, idef_region: definition.region, loopcall: false,
          loop_entry_depth: nil
        )
        state.program = definition.program
        state.ip = definition.start_idx
        state.region = definition.region
        :continue
      end

      def push_values(state, values, ins)
        return if values.nil? || values.empty?

        if state.stack.nil?
          return
        end

        state.stack.concat(values)
        if @max_stack && state.stack.length > @max_stack && !state.overflow_reported
          state.overflow_reported = true
          add_finding(:warning,
                      "stack depth #{state.stack.length} exceeds " \
                      "maxp.maxStackElements (#{@max_stack})",
                      location(state.program, ins.offset))
        end
      end

      def pop_values(state, count, ins, op_name = nil)
        op_name ||= ins.name
        if state.stack.nil?
          return Array.new(count, :unknown)
        end

        if state.stack.length < count
          add_finding(:error,
                      "stack underflow at #{op_name}: needs #{count} operand(s), " \
                      "stack has #{state.stack.length}",
                      location(state.program, ins.offset))
          state.stack = nil
          return Array.new(count, :unknown)
        end
        state.stack.pop(count)
      end

      def handle_stack_op(state, ins)
        case ins.name
        when "DUP"
          vals = pop_values(state, 1, ins)
          push_values(state, vals + vals, ins)
        when "SWAP"
          vals = pop_values(state, 2, ins)
          push_values(state, [vals[1], vals[0]], ins)
        when "ROLL"
          vals = pop_values(state, 3, ins)
          push_values(state, [vals[1], vals[2], vals[0]], ins)
        when "POP"
          pop_values(state, 1, ins)
        when "CINDEX"
          k = pop_values(state, 1, ins)[0]
          if k.is_a?(Integer) && k.positive? && k <= state.stack&.length.to_i
            push_values(state, [state.stack[-k]], ins)
          elsif state.stack
            add_finding(:warning,
                        "CINDEX index #{k.inspect} out of range " \
                        "(stack depth #{state.stack.length})",
                        location(state.program, ins.offset))
            push_values(state, [:unknown], ins)
          end
        when "MINDEX"
          k = pop_values(state, 1, ins)[0]
          if state.stack && k.is_a?(Integer) && k.positive? &&
              k <= state.stack.length
            value = state.stack.delete_at(-k)
            state.stack << value
          elsif state.stack
            add_finding(:warning,
                        "MINDEX index #{k.inspect} out of range " \
                        "(stack depth #{state.stack.length})",
                        location(state.program, ins.offset))
          end
        when "DEPTH"
          push_values(state, [state.stack ? state.stack.length : :unknown], ins)
        end
      end

      def handle_sloop(state, ins)
        value = pop_values(state, 1, ins)[0]
        return unless value != :unknown

        if value.is_a?(Integer)
          if value.negative?
            add_finding(:error, "SLOOP count is negative: #{value}",
                        location(state.program, ins.offset))
            state.loop = :unknown
          elsif value > 0xFFFF
            add_finding(:warning,
                        "SLOOP count #{value} exceeds 65535; clamped",
                        location(state.program, ins.offset))
            state.loop = 0xFFFF
          else
            state.loop = value
          end
        else
          state.loop = :unknown
        end
      end

      def handle_loop_pop(state, ins, extra)
        loop_count = state.loop
        if loop_count == :unknown || !loop_count.is_a?(Integer)
          state.stack = nil
          state.ip += 1
          report_unbounded_loop_pop(state, ins)
          return :continue
        end
        need = extra + loop_count
        if state.stack && state.stack.length < need
          add_finding(:error,
                      "stack underflow at #{ins.name}: needs #{need} " \
                      "operand(s), stack has #{state.stack.length}",
                      location(state.program, ins.offset))
          state.stack = nil
          state.ip += 1
          return :continue
        end
        state.stack&.pop(need)
        state.ip += 1
        :continue
      end

      def report_unbounded_loop_pop(state, ins)
        key = "loop-unknown:#{state.program.id}"
        return if @finding_keys.key?(key)

        add_finding(:warning,
                    "loop count is not statically known at #{ins.name}; " \
                    "stack checks skipped",
                    location(state.program, ins.offset))
        @finding_keys[key] = true
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity
      def handle_delta(state, ins)
        count = pop_values(state, 1, ins)[0]
        unless count.is_a?(Integer)
          state.stack = nil
          state.ip += 1
          return :continue
        end
        if count.negative?
          add_finding(:error, "#{ins.name} count is negative: #{count}",
                      location(state.program, ins.offset))
          state.stopped = true
          return :stop
        end
        need = count * 2
        if state.stack && state.stack.length < need
          add_finding(:error,
                      "stack underflow at #{ins.name}: needs #{1 + need} " \
                      "operand(s), stack has #{1 + state.stack.length}",
                      location(state.program, ins.offset))
          state.stack = nil
          state.stopped = true
          return :stop
        end
        state.stack&.pop(need)
        state.ip += 1
        :continue
      end

      # rubocop:disable Metrics/MethodLength
      def handle_jmpr(state, ins)
        offset = pop_values(state, 1, ins)[0]
        unless offset.is_a?(Integer)
          warn_unresolved_jump(state, ins)
          state.stopped = true
          return :stop
        end
        target = validate_jump_target(state.program, state.region, ins, offset)
        if target.nil?
          state.stopped = true
          return :stop
        end
        state.ip = target
        :continue
      end

      def handle_jrot(state, ins, states)
        args = pop_values(state, 2, ins)
        offset = args[0]
        condition = args[1]
        unless offset.is_a?(Integer)
          warn_unresolved_jump(state, ins)
          state.stopped = true
          return :stop
        end
        target = validate_jump_target(state.program, state.region, ins, offset)
        if condition.is_a?(Integer)
          taken = ins.name == "JROT" ? !condition.zero? : condition.zero?
          if taken
            if target.nil?
              state.stopped = true
              return :stop
            end
            state.ip = target
          else
            state.ip += 1
          end
          return :continue
        end
        if target
          branch = fork_state(state)
          branch.ip = target
          states << branch
        end
        state.ip += 1
        :continue
      end
      # rubocop:enable Metrics/MethodLength

      def warn_unresolved_jump(state, ins)
        key = "jump-unknown:#{state.program.id}:#{ins.offset}"
        return if @finding_keys.key?(key)

        add_finding(:warning,
                    "jump offset at #{ins.name} is not statically known",
                    location(state.program, ins.offset))
        @finding_keys[key] = true
      end

      def validate_jump_target(program, region, ins, offset)
        target_offset = ins.offset + offset
        target_idx = program.by_offset[target_offset]
        if target_idx.nil?
          add_finding(:error,
                      "jump target 0x#{format('%04X', target_offset)} " \
                      "(offset #{offset}) is not an instruction boundary",
                      location(program, ins.offset))
          return nil
        end
        unless region.include?(target_idx)
          add_finding(:error,
                      "jump target 0x#{format('%04X', target_offset)} " \
                      "(offset #{offset}) is outside #{region.label}",
                      location(program, ins.offset))
          return nil
        end
        target_idx
      end

      # rubocop:disable-next Metrics/MethodLength
      def handle_if(state, ins, states)
        condition = pop_values(state, 1, ins)[0]
        pair = state.program.if_matches[state.ip]
        false_target = if pair
                         pair[:else_idx] ? pair[:else_idx] + 1 : pair[:eif_idx] + 1
                       else
                         state.ip + 1
                       end
        if condition.is_a?(Integer)
          state.ip = condition.zero? ? false_target : state.ip + 1
        else
          if false_target != state.ip + 1
            branch = fork_state(state)
            branch.ip = false_target
            states << branch
          end
          state.ip += 1
        end
        :continue
      end

      def handle_call(state, ins)
        fn = pop_values(state, 1, ins)[0]
        unless fn.is_a?(Integer)
          add_finding(:warning,
                      "CALL target is not statically known",
                      location(state.program, ins.offset))
          state.stack = nil
          state.ip += 1
          return
        end
        definition = @functions[fn]
        unless definition
          add_finding(:error, "CALL to undefined function #{fn}",
                      location(state.program, ins.offset))
          state.stopped = true
          return
        end
        enter_definition(state, definition, ins, remaining: 0)
      end

      def handle_loopcall(state, ins)
        args = pop_values(state, 2, ins)
        count = args[0]
        fn = args[1]
        unless fn.is_a?(Integer)
          add_finding(:warning,
                      "LOOPCALL target is not statically known",
                      location(state.program, ins.offset))
          state.stack = nil
          state.ip += 1
          return
        end
        definition = @functions[fn]
        unless definition
          add_finding(:error, "LOOPCALL to undefined function #{fn}",
                      location(state.program, ins.offset))
          state.stopped = true
          return
        end
        if count.is_a?(Integer)
          if count <= 0
            state.ip += 1
            return
          end
          if count > @limits[:loopcall]
            add_finding(:warning,
                        "LOOPCALL count #{count} exceeds bound " \
                        "(#{@limits[:loopcall]})",
                        location(state.program, ins.offset))
            count = @limits[:loopcall]
          end
          enter_definition(state, definition, ins, remaining: count - 1,
                                                   loopcall: true)
        else
          add_finding(:warning,
                      "LOOPCALL count is not statically known at " \
                      "#{location(state.program, ins.offset)}",
                      location(state.program, ins.offset))
          enter_definition(state, definition, ins, remaining: 0,
                                                   unknown_after: true,
                                                   loopcall: true)
        end
      end

      def enter_definition(state, definition, ins, remaining:,
                           unknown_after: false, loopcall: false)
        if state.frames.length >= @limits[:call_depth]
          add_finding(:warning,
                      "function call depth limit (#{@limits[:call_depth]}) " \
                      "exceeded",
                      location(state.program, ins.offset))
          state.stopped = true
          return
        end
        state.frames << Frame.new(
          program: state.program, ip: state.ip + 1, region: state.region,
          func_id: definition.id, remaining: remaining,
          unknown_after: unknown_after, kind: definition.kind,
          idef_region: nil, loopcall: loopcall,
          loop_entry_depth: state.stack&.length
        )
        state.program = definition.program
        state.ip = definition.start_idx
        state.region = definition.region
      end

      def handle_definition_marker(state, ins)
        if state.program.kind == :glyph
          add_finding(:error, "#{ins.name} is not allowed in glyph instructions",
                      location(state.program, ins.offset))
          state.stopped = true
          return
        end
        end_idx = state.program.def_end_by_idx[state.ip]
        unless end_idx
          add_finding(:error, "unterminated #{ins.name}",
                      location(state.program, ins.offset))
          state.stopped = true
          return
        end
        pop_values(state, 1, ins)
        state.ip = end_idx + 1
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity, Metrics/AbcSize
      def handle_endf(state, ins)
        if state.frames.empty?
          add_finding(:error, "ENDF without matching FDEF/IDEF",
                      location(state.program, ins.offset))
          state.stopped = true
          return :stop
        end
        frame = state.frames.pop
        if frame.unknown_after
          state.stopped = true
          return :stop
        end
        if frame.loopcall && frame.remaining.positive?
          apply_loopcall_summary(state, frame)
          return :continue
        end
        state.program = frame.program
        state.ip = frame.ip
        state.region = frame.region
        :continue
      end

      # LOOPCALL iterations repeat the same callee. The first iteration runs
      # through the body and validates it; the remaining iterations are not
      # unrolled (a large loop count must not blow the step budget). Because
      # a callee may consume or rewrite stack values differently on later
      # iterations, the caller's stack is marked unknown rather than
      # extrapolated linearly.
      def apply_loopcall_summary(state, frame)
        caller_program = frame.program
        caller_ip = frame.ip
        state.stack = nil
        state.program = caller_program
        state.ip = caller_ip
        state.region = frame.region
      end

      def handle_rcvt(state, ins)
        index = pop_values(state, 1, ins)[0]
        check_cvt_index(state, index, "RCVT", ins)
        push_values(state, [:unknown], ins)
      end

      def handle_wcvt(state, ins)
        args = pop_values(state, 2, ins)
        check_cvt_index(state, args[0], ins.name, ins)
      end

      def handle_rs(state, ins)
        index = pop_values(state, 1, ins)[0]
        value = if index.is_a?(Integer)
                  state.storage.fetch(index, :unknown)
                else
                  :unknown
                end
        push_values(state, [value], ins)
      end

      def handle_ws(state, ins)
        args = pop_values(state, 2, ins)
        index = args[0]
        state.storage[index] = args[1] if index.is_a?(Integer) && !state.storage.nil?
      end

      def handle_miap(state, ins)
        args = pop_values(state, 2, ins)
        check_cvt_index(state, args[1], "MIAP", ins)
      end

      def check_cvt_index(state, index, op_name, ins)
        return unless index.is_a?(Integer)
        return if index >= 0 && index < @cvt_count

        add_finding(:error,
                    "#{op_name} CVT index #{index} out of range " \
                    "(cvt has #{@cvt_count} entries)",
                    location(state.program, ins.offset))
      end

      # rubocop:disable-next Metrics/MethodLength
      def handle_generic(state, ins)
        args = pop_values(state, ins.pops.to_i, ins)
        results = compute_generic_results(ins, args)
        push_values(state, results, ins)
      end

      def compute_generic_results(ins, args)
        if ins.pushes.to_i.zero?
          return []
        end

        value = compute_value(ins.name, args)
        Array.new(ins.pushes.to_i) do |i|
          i.zero? ? value : :unknown
        end
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity
      def compute_value(name, args)
        return :unknown unless args.all?(Integer)

        a, b = args
        case name
        when "ADD" then a + b
        when "SUB" then a - b
        when "NEG" then -a
        when "ABS" then a.abs
        when "FLOOR" then a & ~63
        when "CEILING" then (a + 63) & ~63
        when "MUL"
          product = a * b
          (product % 64).zero? ? product / 64 : :unknown
        when "DIV"
          b != 0 && ((a * 64) % b).zero? ? (a * 64) / b : :unknown
        when "MIN" then [a, b].min
        when "MAX" then [a, b].max
        when "LT" then a < b ? 1 : 0
        when "LTEQ" then a <= b ? 1 : 0
        when "GT" then a > b ? 1 : 0
        when "GTEQ" then a >= b ? 1 : 0
        when "EQ" then a == b ? 1 : 0
        when "NEQ" then a == b ? 0 : 1
        when "AND" then a != 0 && b != 0 ? 1 : 0
        when "OR" then a != 0 || b != 0 ? 1 : 0
        when "NOT" then a.zero? ? 1 : 0
        else :unknown
        end
      end

      # ----------------------------------------------------------------
      # Findings
      # ----------------------------------------------------------------

      def location(program, offset)
        "#{program.name}@0x#{format('%04X', offset)}"
      end

      def add_finding(severity, message, location)
        key = [severity, message, location]
        return if @finding_keys.key?(key)
        return if @findings.length >= MAX_FINDINGS

        @finding_keys[key] = true
        @findings << Finding.new(severity: severity.to_s, message: message,
                                 location: location)
      end
    end
  end
end
