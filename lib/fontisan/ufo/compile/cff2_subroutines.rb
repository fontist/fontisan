# frozen_string_literal: true

module Fontisan
  module Ufo
    module Compile
      # CFF2 subroutine utilities — bias calculation, INDEX building, call
      # operand encoding, and charstring subroutinization.
      #
      # Subroutines are shared charstring sequences referenced by index
      # from the caller. CFF2 supports two kinds:
      #   - GlobalSubr: shared across all CharStrings, called via callgsubr
      #   - LocalSubr: per Font DICT, called via callsubr
      #
      # The bias for callsubr/callgsubr index lookup is:
      #   0-1239       → bias 107
      #   1240-33899   → bias 1131
      #   33900+       → bias 32768
      #
      # The subroutinizer works on CFF2 instruction boundaries: fragments
      # are complete stack-neutral instruction sequences (never splitting
      # number encodings, hint operators/mask bytes, or blend operand
      # groups). Hint operators are kept inline in the caller so hint
      # state is never disturbed; fragments containing blend sequences are
      # copied verbatim so their operands and offsets are preserved.
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/cff2#charstring-operators
      module Cff2Subrs
        CALLSUBR_OPERATOR = 10
        CALLGSUBR_OPERATOR = 29
        RETURN_OPERATOR = 11
        ENDCHAR_OPERATOR = 14
        VSINDEX_OPERATOR = 15
        BLEND_OPERATOR = 16
        STEM_OPERATORS = [1, 3, 18, 23].freeze
        HINTMASK_OPERATORS = [19, 20].freeze
        FLEX_OPERATORS = [[12, 34], [12, 35], [12, 36], [12, 37]].freeze
        DRAWING_OPERATORS = [4, 5, 6, 7, 8, 21, 22, 24, 25, 26, 27, 30,
                             31].freeze
        RETURN_BYTE = "\x0b".b
        EMPTY_INDEX_BYTESIZE = 4
        SUBR_FIXED_OVERHEAD = 5 # return op + amortized INDEX overhead
        SINGLE_BYTE_CALL_INDEX_LIMIT = 215

        # Calculate the bias for subroutine index lookup.
        # @param count [Integer] number of subroutines in the INDEX
        # @return [Integer] bias
        def self.bias(count)
          return 107 if count < 1240
          return 1131 if count < 33_900

          32_768
        end

        # Build a Subr INDEX (same structure for Global and Local).
        # @param subrs [Array<String>] charstring bytes for each subr
        # @return [String] INDEX binary
        def self.build_index(subrs)
          Tables::Cff2::IndexBuilder.build(subrs.map(&:b))
        end

        # Encode an integer (or float) using CFF2 charstring number
        # encoding.
        # @param value [Integer, Float]
        # @return [String]
        def self.encode_integer(value)
          value = value.round if value.is_a?(Float) && value == value.round

          if value.is_a?(Float)
            fixed = (value * 65_536.0).round
            [255].pack("C") + [fixed].pack("l>")
          elsif value.between?(-107, 107)
            [value + 139].pack("C")
          elsif value.between?(108, 1131)
            adjusted = value - 108
            [247 + (adjusted >> 8), adjusted & 0xFF].pack("CC")
          elsif value.between?(-1131, -108)
            adjusted = -value - 108
            [251 + (adjusted >> 8), adjusted & 0xFF].pack("CC")
          elsif value.between?(-32_768, 32_767)
            [28].pack("C") + [value].pack("s>")
          else
            fixed = (value.to_f * 65_536.0).round
            [255].pack("C") + [fixed].pack("l>")
          end
        end

        # Call operator byte for a subroutine type.
        # @param type [Symbol] :global or :local
        # @return [Integer]
        def self.call_operator(type)
          case type
          when :local then CALLSUBR_OPERATOR
          when :global then CALLGSUBR_OPERATOR
          else raise ArgumentError, "unknown subroutine type: #{type.inspect}"
          end
        end

        # Encode a biased subroutine call operand plus call operator.
        # @param subr_index [Integer] zero-based subroutine index
        # @param count [Integer] number of subroutines in the target INDEX
        # @param type [Symbol] :global (callgsubr) or :local (callsubr)
        # @return [String] encoded call bytes
        def self.encode_call(subr_index, count:, type: :global)
          biased = subr_index - bias(count)
          encode_integer(biased) + [call_operator(type)].pack("C")
        end

        # Alias matching the CFF1 subroutine builder naming.
        # @see .encode_call
        def self.create_call(subr_index, count:, type: :global)
          encode_call(subr_index, count: count, type: type)
        end

        # Detect repeated stack-neutral fragments across charstrings,
        # extract them into subroutines, and rewrite callers with biased
        # call operands.
        #
        # @param charstrings [Array<String>, Hash<Integer, String>]
        #   charstrings in gid order (Hash preserves keys)
        # @param type [Symbol] :global (callgsubr) or :local (callsubr)
        # @param num_regions [Integer, nil] variation region count used to
        #   decode blend operands (required for charstrings containing
        #   blend operators; those charstrings are left untouched when nil)
        # @param min_length [Integer] minimum fragment length in bytes
        # @param max_fragments [Integer] maximum instructions per fragment
        # @param max_subrs [Integer] maximum number of subroutines
        # @return [Hash] :charstrings, :subrs, :bias, :type, :savings,
        #   :selected_count, :replaced_count
        def self.subroutinize(charstrings, type: :global, num_regions: nil,
                              min_length: 4, max_fragments: 16,
                              max_subrs: 65_535)
          call_operator(type)
          hash_input = charstrings.is_a?(Hash)
          keys = hash_input ? charstrings.keys : nil
          list = hash_input ? charstrings.values : charstrings
          subroutinizer = Subroutinizer.new(
            list, type: type, num_regions: num_regions,
                  min_length: min_length, max_fragments: max_fragments,
                  max_subrs: max_subrs
          )
          result = subroutinizer.run
          if hash_input
            result[:charstrings] = keys.zip(result[:charstrings]).to_h
          end
          result
        end

        # Tokenizes CFF2 charstrings into stack-neutral instruction units
        # grouped into barrier-free runs.
        class Tokenizer
          Unit = Struct.new(:start, :stop, :bytes, keyword_init: true)

          # @param bytes [String] CFF2 charstring bytes
          # @param region_count [Integer, nil] region count for blend
          def initialize(bytes, region_count: nil)
            @bytes = bytes.b
            @region_count = region_count
            @pos = 0
            @stack = []
            @stems = 0
            @instructions = []
          end

          # @return [Array<Array<Unit>>, nil] runs of units, or nil when
          #   the charstring cannot be safely subroutinized
          def tokenize
            return nil unless parse_instructions?

            build_runs
          end

          private

          def operand_byte?(byte)
            !(byte <= 31 && byte != 28)
          end

          def parse_instructions?
            while @pos < @bytes.bytesize
              instruction = parse_instruction
              return false if instruction.nil?

              @instructions << instruction
              if instruction[:terminal]
                break
              end
            end
            true
          end

          def parse_instruction
            start = @pos
            depth_before = @stack.size
            while @pos < @bytes.bytesize &&
                operand_byte?(@bytes.getbyte(@pos))
              result = read_number
              return nil if result.nil?

              @stack << result
            end
            return nil if @pos >= @bytes.bytesize

            operator = read_operator
            return nil if operator.nil?

            result = apply_operator(operator)
            return nil if result == :invalid

            {
              start: start,
              stop: @pos,
              depth_before: depth_before,
              depth_after: @stack.size,
              barrier: result == :barrier,
              terminal: result == :terminal,
            }
          end

          def read_number
            byte = @bytes.getbyte(@pos)
            case byte
            when 28
              return nil if @pos + 2 >= @bytes.bytesize

              b1 = @bytes.getbyte(@pos + 1)
              b2 = @bytes.getbyte(@pos + 2)
              @pos += 3
              value = (b1 << 8) | b2
              value > 0x7FFF ? value - 0x10000 : value
            when 32..246
              @pos += 1
              byte - 139
            when 247..250
              return nil if @pos + 1 >= @bytes.bytesize

              b2 = @bytes.getbyte(@pos + 1)
              @pos += 2
              (byte - 247) * 256 + b2 + 108
            when 251..254
              return nil if @pos + 1 >= @bytes.bytesize

              b2 = @bytes.getbyte(@pos + 1)
              @pos += 2
              -(byte - 251) * 256 - b2 - 108
            when 255
              return nil if @pos + 4 >= @bytes.bytesize

              raw = @bytes.byteslice(@pos + 1, 4).unpack1("l>")
              @pos += 5
              raw / 65_536.0
            end
          end

          def read_operator
            byte = @bytes.getbyte(@pos)
            if byte == 12
              return nil if @pos + 1 >= @bytes.bytesize

              second = @bytes.getbyte(@pos + 1)
              @pos += 2
              [12, second]
            else
              @pos += 1
              byte
            end
          end

          def apply_operator(operator)
            if operator.is_a?(Array)
              return :invalid unless FLEX_OPERATORS.include?(operator)

              @stack.clear
              return :ok
            end

            case operator
            when CALLSUBR_OPERATOR, CALLGSUBR_OPERATOR
              return :invalid if @stack.empty?

              @stack.pop
              return :invalid unless @stack.empty?

              :barrier
            when RETURN_OPERATOR
              @stack.clear
              :terminal
            when ENDCHAR_OPERATOR
              @stack.clear
              :terminal
            when VSINDEX_OPERATOR
              return :invalid if @stack.empty?

              @stack.pop
              @stack.clear
              :barrier
            when BLEND_OPERATOR
              apply_blend
            when *STEM_OPERATORS
              @stems += @stack.size / 2
              @stack.clear
              :barrier
            when *HINTMASK_OPERATORS
              apply_hintmask
            when *DRAWING_OPERATORS
              @stack.clear
              :ok
            else
              :invalid
            end
          end

          def apply_blend
            return :invalid if @region_count.nil?
            return :invalid if @stack.empty?

            num_values = @stack.pop
            unless num_values.is_a?(Integer) && num_values.positive?
              return :invalid
            end

            required = num_values * (@region_count + 1)
            return :invalid if @stack.size < required

            @stack.pop(required)
            num_values.times { @stack << 0 }
            :ok
          end

          def apply_hintmask
            @stems += @stack.size / 2
            @stack.clear
            mask_bytes = (@stems + 7) / 8
            if @pos + mask_bytes > @bytes.bytesize
              return :invalid
            end

            @pos += mask_bytes
            :barrier
          end

          def build_runs
            runs = []
            run = []
            pending = []
            @instructions.each do |instruction|
              if instruction[:barrier] || instruction[:terminal]
                unless instruction[:depth_before].zero? &&
                    instruction[:depth_after].zero?
                  return nil
                end

                runs << run unless run.empty?
                run = []
                pending = []
                next
              end

              if pending.empty?
                return nil unless instruction[:depth_before].zero?
              elsif instruction[:depth_before] != pending.last[:depth_after]
                return nil
              end

              pending << instruction
              if instruction[:depth_after].zero?
                run << build_unit(pending)
                pending = []
              elsif instruction[:depth_after].negative?
                return nil
              end
            end
            runs << run unless run.empty?
            runs
          end

          def build_unit(instructions)
            start = instructions.first[:start]
            stop = instructions.last[:stop]
            Unit.new(start: start, stop: stop,
                     bytes: @bytes.byteslice(start, stop - start))
          end
        end

        # Greedy fragment selector and rewriter.
        class Subroutinizer
          Candidate = Struct.new(:bytes, :occurrences, keyword_init: true)

          # @param charstrings [Array<String>]
          # @param type [Symbol]
          # @param num_regions [Integer, nil]
          # @param min_length [Integer]
          # @param max_fragments [Integer]
          # @param max_subrs [Integer]
          def initialize(charstrings, type: :global, num_regions: nil,
                         min_length: 4, max_fragments: 16,
                         max_subrs: 65_535)
            @charstrings = charstrings.map(&:b)
            @type = type
            @num_regions = num_regions
            @min_length = min_length
            @max_fragments = max_fragments
            @max_subrs = max_subrs
          end

          # @return [Hash] subroutinization result
          def run
            tokenized = @charstrings.map do |bytes|
              Tokenizer.new(bytes, region_count: @num_regions).tokenize
            end
            candidates = collect_candidates(tokenized)
            selected = select_candidates(candidates)
            build_result(selected)
          end

          private

          def collect_candidates(tokenized)
            candidates = {}
            tokenized.each_with_index do |runs, char_index|
              next if runs.nil?

              runs.each do |run|
                collect_run_candidates(candidates, run, char_index)
              end
            end
            candidates.values
          end

          def collect_run_candidates(candidates, run, char_index)
            count = run.size
            count.times do |start_idx|
              limit = [count, start_idx + @max_fragments].min
              (start_idx...limit).each do |end_idx|
                record_candidate(candidates, run, start_idx, end_idx,
                                 char_index)
              end
            end
          end

          def record_candidate(candidates, run, start_idx, end_idx, char_index)
            start = run[start_idx].start
            stop = run[end_idx].stop
            length = stop - start
            return if length < @min_length

            fragment = @charstrings[char_index].byteslice(start, length)
            candidate = candidates[fragment] ||=
              Candidate.new(bytes: fragment, occurrences: [])
            candidate.occurrences << {
              char_index: char_index,
              start: start,
              stop: stop,
            }
          end

          def select_candidates(candidates)
            covered = Hash.new { |hash, key| hash[key] = [] }
            selected = []
            sorted = candidates.sort_by do |candidate|
              [-estimated_savings(candidate.bytes.bytesize,
                                  candidate.occurrences.size, 2),
               -candidate.bytes.bytesize, candidate.bytes]
            end
            sorted.each do |candidate|
              break if selected.size >= @max_subrs

              free = free_occurrences(candidate.occurrences, covered)
              next if free.size < 2

              call_length = selected.size < SINGLE_BYTE_CALL_INDEX_LIMIT ? 2 : 3
              next unless profitable?(candidate.bytes.bytesize, free.size,
                                      call_length)

              selected << { bytes: candidate.bytes, occurrences: free }
              free.each do |occ|
                covered[occ[:char_index]] << [occ[:start], occ[:stop]]
              end
            end
            selected
          end

          def estimated_savings(fragment_length, occurrences, call_length)
            occurrences * (fragment_length - call_length) -
              fragment_length - SUBR_FIXED_OVERHEAD
          end

          def profitable?(fragment_length, occurrences, call_length)
            estimated_savings(fragment_length, occurrences, call_length).positive?
          end

          def free_occurrences(occurrences, covered)
            free = []
            taken = Hash.new { |hash, key| hash[key] = [] }
            occurrences.sort_by do |occ|
              [occ[:char_index], occ[:start], occ[:stop]]
            end.each do |occ|
              ranges = covered[occ[:char_index]] + taken[occ[:char_index]]
              next if ranges.any? do |range_start, range_stop|
                occ[:start] < range_stop && range_start < occ[:stop]
              end

              free << occ
              taken[occ[:char_index]] << [occ[:start], occ[:stop]]
            end
            free
          end

          def build_result(selected)
            return empty_result if selected.empty?

            replacements = build_replacements(selected)
            rewritten = rewrite_charstrings(replacements)
            subrs = selected.map { |subr| subr[:bytes] + RETURN_BYTE }
            index_size = Cff2Subrs.build_index(subrs).bytesize
            original_total = @charstrings.sum(&:bytesize) +
              EMPTY_INDEX_BYTESIZE
            new_total = rewritten.sum(&:bytesize) + index_size
            return empty_result if new_total >= original_total

            {
              charstrings: rewritten,
              subrs: subrs,
              bias: Cff2Subrs.bias(subrs.size),
              type: @type,
              savings: original_total - new_total,
              selected_count: subrs.size,
              replaced_count: replacements.values.sum(&:size),
            }
          end

          def build_replacements(selected)
            replacements = Hash.new { |hash, key| hash[key] = [] }
            selected.each_with_index do |subr, subr_index|
              call = Cff2Subrs.encode_call(subr_index, count: selected.size,
                                                       type: @type)
              subr[:occurrences].each do |occ|
                replacements[occ[:char_index]] << [occ[:start], occ[:stop],
                                                   call]
              end
            end
            replacements
          end

          def rewrite_charstrings(replacements)
            @charstrings.each_with_index.map do |bytes, index|
              list = replacements[index]
              next bytes.dup if list.empty?

              out = bytes.dup
              list.sort_by { |start, _stop, _call| -start }.each do |start, stop, call|
                out[start...stop] = call
              end
              out
            end
          end

          def empty_result
            {
              charstrings: @charstrings.map(&:dup),
              subrs: [],
              bias: Cff2Subrs.bias(0),
              type: @type,
              savings: 0,
              selected_count: 0,
              replaced_count: 0,
            }
          end
        end
      end
    end
  end
end
