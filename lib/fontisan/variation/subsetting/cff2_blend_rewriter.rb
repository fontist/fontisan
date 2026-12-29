# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Rewrites CFF2 blend operators when ItemVariationStore regions are
      # pruned by axis subsetting.
      #
      # CFF2 blend operands are `base_1..base_n`, then `n` groups of `k`
      # deltas (where `k` is the region count of the ItemVariationData
      # selected by the current `vsindex`), then `n`. Pruning a region
      # reduces `k`; the corresponding delta operands must be removed from
      # every blend in CharStrings, subroutines and Private DICTs.
      #
      # The rewriter tokenizes each program, simulates the Type 2 stack to
      # identify the vsindex and operand tokens of every blend, and removes
      # only the dropped delta operands. Retained tokens keep their original
      # bytes.
      class Cff2BlendRewriter
        # One program token. +kind+ is :number, :operator or :mask.
        Token = Struct.new(:kind, :value, :raw, :op)
        # One operand stack entry.
        Entry = Struct.new(:value, :token_ref)
        # Mutable per-charstring Type 2 execution state.
        State = Struct.new(:stack, :vsindex, :transient, :fd_index)

        ARITHMETIC_OPS = [
          [12, 3], [12, 4], [12, 5], [12, 9], [12, 10], [12, 11],
          [12, 12], [12, 14], [12, 15], [12, 18], [12, 20], [12, 21],
          [12, 22], [12, 23], [12, 24], [12, 26], [12, 27], [12, 28],
          [12, 29], [12, 30]
        ].freeze
        FLEX_OPS = [12, 34, 12, 35, 12, 36, 12, 37].freeze
        STEM_OPS = [1, 3, 18, 23].freeze
        HINT_MASK_OPS = [19, 20].freeze

        # Returned by {#rewrite}.
        Result = Struct.new(:charstrings, :global_subrs, :local_subrs,
                            :private_dicts, :default_vsindexes)

        # Raised when a blend operand cannot be removed because it is not a
        # direct number token (e.g. produced by arithmetic).
        class UnsupportedBlendOperand < StandardError; end
        # Raised when the same subr token would need different keep/drop
        # decisions under different execution contexts.
        class ContextConflict < StandardError; end

        # @param region_plans [Array<Hash>] per-vsindex
        #   { old_count: Integer, keep: Array<Integer> } for axis pruning,
        #   or { old_count: Integer, groups: Array<Array<Integer>> } for
        #   region merging (each group lists source positions summed into
        #   one output delta)
        # @param charstrings [Array<String>]
        # @param fd_select [Array<Integer>, nil]
        # @param global_subrs [Array<String>]
        # @param local_subrs [Array<Array<String>>] per FD index
        # @param private_dicts [Array<String>, nil] per FD index
        def initialize(region_plans:, charstrings:, fd_select:,
                       global_subrs: [], local_subrs: [], private_dicts: [])
          @region_plans = region_plans
          @charstrings = charstrings
          @fd_select = fd_select
          @global_subrs = global_subrs
          @local_subrs = local_subrs
          @private_dicts = private_dicts
          @programs = {}
          @decisions = Hash.new { |hash, key| hash[key] = {} }
          @default_vsindexes = []
        end

        # @return [Result]
        def rewrite
          rewrite_private_dicts
          tokenize_programs
          simulate_charstrings
          Result.new(
            rewritten_charstrings,
            rewritten_global_subrs,
            rewrite_local_subrs,
            @rewritten_private_dicts,
            @default_vsindexes,
          )
        rescue UnsupportedBlendOperand, ContextConflict => e
          raise SubsettingError, "CFF2 axis subsetting failed: #{e.message}"
        end

        private

        # ---- region plans -------------------------------------------------

        def plan_for(vsindex)
          @region_plans[vsindex] || { old_count: 0, keep: [] }
        end

        # Source positions merged into each output delta position.
        def plan_groups(plan)
          groups = plan[:groups]
          return groups if groups

          (plan[:keep] || []).zip
        end

        # ---- Private DICT blend rewriting --------------------------------

        def rewrite_private_dicts
          @rewritten_private_dicts = @private_dicts.each_with_index.map do |bytes, fd_index|
            next nil if bytes.nil?

            rewritten, default_vsindex = rewrite_dict(bytes)
            @default_vsindexes[fd_index] = default_vsindex
            rewritten
          end
        end

        def rewrite_dict(bytes)
          tokens = tokenize_dict(bytes)
          operands = []
          out = []
          vsindex = 0
          tokens.each do |token|
            if token.kind == :number
              operands << token
              next
            end

            operator = token.op
            if operator == 22 # vsindex
              vsindex = operands.last&.value.to_i
              out.concat(operands)
              operands.clear
              out << token
            elsif operator == 23 # blend
              out.concat(filter_dict_blend(operands, vsindex))
              out << token
              operands.clear
            else
              out.concat(operands)
              out << token
              operands.clear
            end
          end
          out.concat(operands)
          [out.map(&:raw).join.b, vsindex]
        end

        def filter_dict_blend(operands, vsindex)
          count_token = operands.last
          if count_token.nil?
            raise UnsupportedBlendOperand, "DICT blend without operand count"
          end

          count = count_token.value.to_i
          plan = plan_for(vsindex)
          old_k = plan[:old_count]
          groups = plan_groups(plan)
          needed = 1 + (count * (old_k + 1))
          if operands.length < needed
            raise UnsupportedBlendOperand,
                  "DICT blend requires #{needed} operands, got #{operands.length}"
          end

          body = operands[-needed, needed - 1]
          bases = body[0, count]
          deltas = body[count..]
          filtered = bases.dup
          count.times do |value_index|
            groups.each do |positions|
              entries = positions.map do |position|
                deltas[(value_index * old_k) + position]
              end
              if positions.length == 1
                filtered << entries.first
              else
                sum = entries.sum(&:value)
                filtered << Token.new(:number, sum,
                                      encode_dict_number(sum), nil)
              end
            end
          end
          filtered << count_token
          filtered
        end

        def encode_dict_number(value)
          if value.is_a?(Float) && value != value.to_i
            Tables::Cff2::DictEncoder.encode_real(value)
          else
            Tables::Cff2::DictEncoder.encode_integer(value.to_i)
          end
        end

        def tokenize_dict(bytes)
          data = bytes.to_s.b
          pos = 0
          tokens = []
          while pos < data.bytesize
            start = pos
            byte = data.getbyte(pos)
            pos += 1
            if byte == 12
              second = data.getbyte(pos)
              raise SubsettingError, "CFF2 DICT escape truncated" if second.nil?

              pos += 1
              tokens << Token.new(:operator, nil, data.byteslice(start, 2), [12, second])
            elsif byte <= 27
              tokens << Token.new(:operator, nil, data.byteslice(start, 1), byte)
            elsif byte == 28
              value = data.byteslice(pos, 2).unpack1("s>")
              pos += 2
              tokens << Token.new(:number, value, data.byteslice(start, 3), nil)
            elsif byte == 29
              value = data.byteslice(pos, 4).unpack1("l>")
              pos += 4
              tokens << Token.new(:number, value, data.byteslice(start, 5), nil)
            elsif byte == 30
              pos, text = read_dict_real(data, pos)
              tokens << Token.new(:number, text.to_f, data.byteslice(start, pos - start), nil)
            elsif byte >= 32 && byte <= 246
              tokens << Token.new(:number, byte - 139, data.byteslice(start, 1), nil)
            elsif byte >= 247 && byte <= 250
              b2 = data.getbyte(pos)
              pos += 1
              value = ((byte - 247) * 256) + b2 + 108
              tokens << Token.new(:number, value, data.byteslice(start, 2), nil)
            elsif byte >= 251 && byte <= 254
              b2 = data.getbyte(pos)
              pos += 1
              value = -((byte - 251) * 256) - b2 - 108
              tokens << Token.new(:number, value, data.byteslice(start, 2), nil)
            else
              raise SubsettingError, "Invalid CFF2 DICT byte #{byte}"
            end
          end
          tokens
        end

        def read_dict_real(data, pos)
          nibbles = []
          loop do
            byte = data.getbyte(pos)
            raise SubsettingError, "CFF2 DICT real truncated" if byte.nil?

            pos += 1
            nibbles << (byte >> 4) << (byte & 0x0F)
            break if (byte & 0x0F) == 0x0F
          end
          text = +""
          nibbles.each do |nibble|
            break if nibble == 0x0F

            case nibble
            when 0..9 then text << nibble.to_s
            when 0x0A then text << "."
            when 0x0B then text << "e"
            when 0x0C then text << "e-"
            when 0x0E then text << "-"
            end
          end
          [pos, text]
        end

        # ---- program tokenization ----------------------------------------

        def tokenize_programs
          @charstrings.each_with_index do |bytes, gid|
            id = [:charstring, gid]
            @programs[id] = { kind: :charstring, tokens: tokenize(bytes, hintmask: true) }
          end
          @global_subrs.each_with_index do |bytes, idx|
            id = [:global_subr, idx]
            @programs[id] = { kind: :global_subr, tokens: tokenize(bytes, hintmask: false) }
          end
          @local_subrs.each_with_index do |subrs, fd|
            (subrs || []).each_with_index do |bytes, idx|
              id = [:local_subr, fd, idx]
              @programs[id] = { kind: :local_subr, fd: fd,
                                tokens: tokenize(bytes, hintmask: false) }
            end
          end
        end

        def tokenize(bytes, hintmask:)
          data = bytes.to_s.b
          pos = 0
          tokens = []
          operand_count = 0
          stems = 0
          while pos < data.bytesize
            start = pos
            byte = data.getbyte(pos)
            pos += 1
            if byte == 12
              second = data.getbyte(pos)
              raise SubsettingError, "CFF2 charstring escape truncated" if second.nil?

              pos += 1
              tokens << Token.new(:operator, nil, data.byteslice(start, 2), [12, second])
              operand_count = 0
            elsif byte <= 31 && byte != 28
              if HINT_MASK_OPS.include?(byte)
                unless hintmask
                  raise SubsettingError,
                        "CFF2 subroutine hintmask is not supported for axis subsetting"
                end
                stems += operand_count / 2
                tokens << Token.new(:operator, nil, data.byteslice(start, 1), byte)
                mask_len = (stems + 7) / 8
                if pos + mask_len > data.bytesize
                  raise SubsettingError, "CFF2 hintmask bytes truncated"
                end

                tokens << Token.new(:mask, nil, data.byteslice(pos, mask_len), nil)
                pos += mask_len
              else
                stems += operand_count / 2 if STEM_OPS.include?(byte)
                tokens << Token.new(:operator, nil, data.byteslice(start, 1), byte)
              end
              operand_count = 0
            elsif byte == 28
              value = data.byteslice(pos, 2).unpack1("s>")
              pos += 2
              tokens << Token.new(:number, value, data.byteslice(start, 3), nil)
              operand_count += 1
            elsif byte >= 32 && byte <= 246
              tokens << Token.new(:number, byte - 139, data.byteslice(start, 1), nil)
              operand_count += 1
            elsif byte >= 247 && byte <= 250
              b2 = data.getbyte(pos)
              pos += 1
              value = ((byte - 247) * 256) + b2 + 108
              tokens << Token.new(:number, value, data.byteslice(start, 2), nil)
              operand_count += 1
            elsif byte >= 251 && byte <= 254
              b2 = data.getbyte(pos)
              pos += 1
              value = -((byte - 251) * 256) - b2 - 108
              tokens << Token.new(:number, value, data.byteslice(start, 2), nil)
              operand_count += 1
            elsif byte == 255
              raw = data.byteslice(pos, 4)
              pos += 4
              value = raw.unpack1("l>") / 65536.0
              tokens << Token.new(:number, value, data.byteslice(start, 5), nil)
              operand_count += 1
            else
              raise SubsettingError, "Invalid CFF2 charstring byte #{byte}"
            end
          end
          tokens
        end

        # ---- simulation ---------------------------------------------------

        def simulate_charstrings
          @charstrings.each_with_index do |bytes, gid|
            next if bytes.nil? || bytes.empty?

            fd_index = @fd_select ? (@fd_select[gid] || 0) : 0
            state = State.new([], @default_vsindexes[fd_index] || 0, [], fd_index)
            run_program([:charstring, gid], state, 0)
          end
        end

        def run_program(id, state, depth)
          raise SubsettingError, "CFF2 subroutine recursion too deep" if depth > 32

          program = @programs[id]
          return unless program

          tokens = program[:tokens]
          index = 0
          while index < tokens.size
            token = tokens[index]
            case token.kind
            when :mask
              # Nothing to execute.
            when :number
              state.stack << Entry.new(token.value, [id, index])
            when :operator
              result = execute_operator(token.op, id, index, state, depth)
              return if result == :return
            end
            index += 1
          end
          nil
        end

        def execute_operator(operator, program_id, token_index, state, depth)
          case operator
          when 15 # vsindex
            entry = pop_entry(state)
            state.vsindex = entry.value.to_i
          when 16 # blend
            handle_charstring_blend(program_id, token_index, state)
          when 10
            call_subr(operator, state, depth, local: true)
          when 29
            call_subr(operator, state, depth, local: false)
          when 11 # return
            return :return
          when 14 # endchar
            return :return
          else
            if ARITHMETIC_OPS.include?(operator)
              execute_arithmetic(operator, state)
            else
              # Drawing, hint and flex operators consume their operands.
              state.stack.clear
            end
          end
          nil
        end

        def pop_entry(state)
          state.stack.pop || Entry.new(0, nil)
        end

        def call_subr(_operator, state, depth, local:)
          entry = pop_entry(state)
          target_index = entry.value.to_i
          if local
            subrs = @local_subrs[state.fd_index] || []
            bias = subr_bias(subrs.length)
            index = target_index + bias
            return if index.negative? || index >= subrs.length

            run_program([:local_subr, state.fd_index, index], state, depth + 1)
          else
            bias = subr_bias(@global_subrs.length)
            index = target_index + bias
            return if index.negative? || index >= @global_subrs.length

            run_program([:global_subr, index], state, depth + 1)
          end
        end

        def subr_bias(count)
          return 0 if count.zero?
          return 107 if count < 1240
          return 1131 if count < 33_900

          32_768
        end

        def handle_charstring_blend(id, token_index, state)
          count_entry = pop_entry(state)
          count = count_entry.value.to_i
          return if count <= 0

          plan = plan_for(state.vsindex)
          old_k = plan[:old_count]
          groups = plan_groups(plan)
          included = groups.flatten
          needed = count * (old_k + 1)
          if state.stack.length < needed
            raise UnsupportedBlendOperand,
                  "blend at #{id.inspect} token #{token_index} requires " \
                  "#{needed} operands, stack has #{state.stack.length}"
          end

          operands = state.stack.pop(needed)
          bases = operands[0, count]
          deltas = operands[count..]
          old_k.times do |region_index|
            next if included.include?(region_index)

            count.times do |value_index|
              entry = deltas[(value_index * old_k) + region_index]
              record_decision(entry, :remove, id, token_index)
            end
          end

          count.times do |value_index|
            groups.each do |positions|
              entries = positions.map do |position|
                deltas[(value_index * old_k) + position]
              end
              if positions.length == 1
                record_decision(entries.first, :keep, id, token_index)
              else
                keep_group_entries(entries, id, token_index)
              end
            end
          end

          count.times do |value_index|
            state.stack << Entry.new(bases[value_index].value, nil)
          end
        end

        # Rewrite a merged group of delta operands into a single summed
        # operand: the first token is replaced and the rest removed.
        def keep_group_entries(entries, id, token_index)
          unless entries.all?(&:token_ref)
            raise UnsupportedBlendOperand,
                  "blend at #{id.inspect} token #{token_index} merges a " \
                  "computed delta operand"
          end

          sum = entries.sum(&:value)
          record_decision(entries.first,
                          [:replace, encode_charstring_number(sum)],
                          id, token_index)
          entries[1..].each do |entry|
            record_decision(entry, :remove, id, token_index)
          end
        end

        def encode_charstring_number(value)
          if value.is_a?(Float) && value != value.to_i
            fixed = (value * 65_536).round
            return [255].pack("C") + [fixed].pack("l>")
          end

          encode_charstring_integer(value.to_i)
        end

        def encode_charstring_integer(value)
          case value
          when -107..107
            [value + 139].pack("C")
          when 108..1131
            v = value - 108
            [(v >> 8) + 247, v & 0xFF].pack("CC")
          when -1131..-108
            v = -value - 108
            [(-(v >> 8)) + 251, -(v & 0xFF) & 0xFF].pack("CC")
          when -32_768..32_767
            [28, value].pack("Cs>")
          else
            fixed = value * 65_536
            [255].pack("C") + [fixed].pack("l>")
          end
        end

        def record_decision(entry, decision, id, token_index)
          ref = entry.token_ref
          if decision == :remove && ref.nil?
            raise UnsupportedBlendOperand,
                  "blend at #{id.inspect} token #{token_index} has a " \
                  "computed delta operand"
          end
          return if ref.nil?

          program_id, tok_index = ref
          decisions = @decisions[program_id]
          existing = decisions[tok_index]
          if existing && existing != decision
            raise ContextConflict,
                  "token #{tok_index} in #{program_id.inspect} is kept in " \
                  "one execution context and dropped in another"
          end
          decisions[tok_index] = decision
        end

        def execute_arithmetic(operator, state)
          case operator
          when [12, 3] # and
            b = pop_value(state)
            a = pop_value(state)
            push_value(state, a.to_i & b.to_i)
          when [12, 4] # or
            b = pop_value(state)
            a = pop_value(state)
            push_value(state, a.to_i | b.to_i)
          when [12, 5] # not
            push_value(state, pop_value(state).to_i.zero? ? 1 : 0)
          when [12, 9] # abs
            push_value(state, pop_value(state).abs)
          when [12, 10] # add
            b = pop_value(state)
            a = pop_value(state)
            push_value(state, a + b)
          when [12, 11] # sub
            b = pop_value(state)
            a = pop_value(state)
            push_value(state, a - b)
          when [12, 12] # div
            b = pop_value(state)
            a = pop_value(state)
            push_value(state, b.zero? ? 0 : a.to_f / b)
          when [12, 14] # neg
            push_value(state, -pop_value(state))
          when [12, 15] # eq
            b = pop_value(state)
            a = pop_value(state)
            push_value(state, a == b ? 1 : 0)
          when [12, 18] # drop
            state.stack.pop
          when [12, 20] # put
            value = pop_value(state)
            index = pop_value(state).to_i
            state.transient[index] = value
          when [12, 21] # get
            index = pop_value(state).to_i
            push_value(state, state.transient[index] || 0)
          when [12, 22] # ifelse
            v2 = pop_value(state)
            v1 = pop_value(state)
            s2 = pop_value(state)
            s1 = pop_value(state)
            push_value(state, v1 <= v2 ? s1 : s2)
          when [12, 23] # random
            push_value(state, 0.0)
          when [12, 24] # mul
            b = pop_value(state)
            a = pop_value(state)
            push_value(state, a * b)
          when [12, 26] # sqrt
            push_value(state, Math.sqrt(pop_value(state).abs))
          when [12, 27] # dup
            entry = state.stack.last
            state.stack << Entry.new(entry ? entry.value : 0, nil)
          when [12, 28] # exch
            a = state.stack.pop
            b = state.stack.pop
            state.stack << (a ? Entry.new(a.value, nil) : Entry.new(0, nil))
            state.stack << (b ? Entry.new(b.value, nil) : Entry.new(0, nil))
          when [12, 29] # index
            index = pop_value(state).to_i
            entry = state.stack[-1 - index] || state.stack.last
            state.stack << Entry.new(entry ? entry.value : 0, nil)
          when [12, 30] # roll
            shift = pop_value(state).to_i
            count = pop_value(state).to_i
            if count.positive? && count <= state.stack.length
              slice = state.stack.pop(count)
              shift %= count
              slice.rotate!(-shift)
              state.stack.concat(slice.map { |e| Entry.new(e.value, nil) })
            end
          else
            state.stack.clear
          end
        end

        def pop_value(state)
          entry = state.stack.pop
          entry ? entry.value : 0
        end

        def push_value(state, value)
          state.stack << Entry.new(value, nil)
        end

        # ---- serialization ------------------------------------------------

        def rewritten_charstrings
          Array.new(@charstrings.length) do |gid|
            serialize_program([:charstring, gid],
                              @programs[[:charstring, gid]][:tokens])
          end
        end

        def rewritten_global_subrs
          Array.new(@global_subrs.length) do |idx|
            serialize_program([:global_subr, idx],
                              @programs[[:global_subr, idx]][:tokens])
          end
        end

        def rewrite_local_subrs
          @local_subrs.each_with_index.map do |subrs, fd|
            (subrs || []).each_with_index.map do |_bytes, idx|
              @programs[[:local_subr, fd, idx]][:tokens].then do |tokens|
                serialize_program([:local_subr, fd, idx], tokens)
              end
            end
          end
        end

        def serialize_program(id, tokens)
          decisions = @decisions[id]
          out = +"".b
          tokens.each_with_index do |token, index|
            decision = decisions[index]
            next if decision == :remove

            out << (decision.is_a?(Array) && decision[0] == :replace ? decision[1] : token.raw)
          end
          out
        end
      end
    end
  end
end
