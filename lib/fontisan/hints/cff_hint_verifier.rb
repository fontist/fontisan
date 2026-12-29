# frozen_string_literal: true

require "stringio"

module Fontisan
  module Hints
    # Bounded validator for CFF1/CFF2 hint data and hint operators.
    #
    # Checks Private DICT hint parameters (BlueValues/OtherBlues/StdHW/StdVW/
    # StemSnapH/V/BlueScale/...) and walks every CharString/Subr checking
    # stem operators, implicit vstem before hintmask/cntrmask, mask byte
    # length and truncation, subroutine bounds/recursion, operand stack
    # limits, and malformed operators. Traversal is capped by step, depth
    # and finding limits so hostile input cannot hang the check.
    class CffHintVerifier
      Finding = Struct.new(:severity, :message, :location, keyword_init: true)

      MAX_STACK_CFF1 = 48
      MAX_STACK_CFF2 = 513
      MAX_SUBR_DEPTH = 16
      MAX_STEPS = 8000
      MAX_FINDINGS = 500
      MAX_STEMS = 96

      Frame = Struct.new(:bytes, :pos, :kind, :index, :active_key,
                         keyword_init: true)
      RunState = Struct.new(:stack, :stems, :width_seen, :steps, :done,
                            :vsindex, :local_subrs, :global_subrs, :label,
                            :cff2, :region_count, keyword_init: true)

      attr_reader :findings

      def initialize(limits: {})
        @limits = { steps: MAX_STEPS, subr_depth: MAX_SUBR_DEPTH,
                    findings: MAX_FINDINGS }.merge(limits)
        @findings = []
        @finding_keys = {}
      end

      # Verify the hinting data of a loaded font's CFF or CFF2 table.
      #
      # @param font [Fontisan::SfntFont]
      # @return [Array<Finding>]
      def verify_font(font)
        @findings = []
        @finding_keys = {}
        if font.has_table?("CFF ")
          raw = font.table_data("CFF ")
          verify_cff1(raw) if raw && !raw.empty?
        end
        if font.has_table?("CFF2")
          raw = font.table_data("CFF2")
          verify_cff2(raw) if raw && !raw.empty?
        end
        @findings
      end

      private

      # ----------------------------------------------------------------
      # CFF1 entry
      # ----------------------------------------------------------------

      def verify_cff1(raw)
        cff = Tables::Cff.read(raw)
        validate_cff1_private_dicts(cff, raw)
        global_subrs = cff.global_subr_index
        charstrings = cff.charstrings_index(0)
        unless charstrings
          add_finding(:error, "CFF table has no CharStrings INDEX", "CFF")
          return
        end

        sources = cff_sources(cff, raw)
        charstrings.count.times do |gid|
          bytes = charstrings[gid]
          next if bytes.nil? || bytes.empty?

          source = if sources[:cid]
                     fds = sources[:fds]
                     fd_idx = (sources[:fd_select][gid] || 0).to_i
                     fds[fd_idx] || fds[0]
                   else
                     sources
                   end
          verify_charstring(
            bytes,
            label: "CFF glyph[#{gid}]",
            cff2: false,
            local_subrs: source && source[:local_subrs],
            global_subrs: global_subrs,
            region_count: 0,
          )
        end
      rescue StandardError => e
        add_finding(:error,
                    "CFF table could not be verified: #{e.class}: #{e.message}",
                    "CFF")
      end

      def validate_cff1_private_dicts(cff, raw)
        if cff.cid_font?(0)
          cff.font_dicts(0).each_with_index do |fd, idx|
            source = parse_private_source(raw, fd.private,
                                          cff2: false)
            next unless source

            validate_private_dict(source[:private],
                                  "CFF FD[#{idx}] Private DICT")
          end
        else
          top = cff.top_dict(0)
          source = parse_private_source(raw, top&.private, cff2: false)
          validate_private_dict(source[:private], "CFF Private DICT") if source
        end
      rescue StandardError => e
        add_finding(:error,
                    "CFF Private DICT could not be parsed: #{e.class}: #{e.message}",
                    "CFF Private DICT")
      end

      def cff_sources(cff, raw)
        if cff.cid_font?(0)
          fds = cff.font_dicts(0).map do |fd|
            parse_private_source(raw, fd.private, cff2: false) ||
              { private: nil, local_subrs: nil }
          end
          {
            cid: true,
            fds: fds,
            fd_select: cff.fd_select(0) || [],
          }
        else
          top = cff.top_dict(0)
          parse_private_source(raw, top&.private, cff2: false) ||
            { private: nil, local_subrs: nil }
        end
      end

      # Parse a [size, offset] Private DICT location plus its Local Subr
      # INDEX from the raw CFF bytes.
      def parse_private_source(raw, private_info, cff2: false, var_store: nil)
        return nil unless private_info.is_a?(Array) && private_info.size == 2

        size, offset = private_info
        return nil if size <= 0 || offset.negative?

        bytes = raw.byteslice(offset, size)
        return nil unless bytes

        priv = Tables::Cff::PrivateDict.new(bytes, cff2: cff2,
                                                   var_store: var_store)
        subrs = nil
        if priv.subrs&.positive?
          abs = offset + priv.subrs
          begin
            io = StringIO.new(raw)
            io.seek(abs)
            subrs = if cff2
                      Tables::Cff2::Index.new(io, abs)
                    else
                      Tables::Cff::Index.new(io, start_offset: abs)
                    end
          rescue StandardError
            subrs = nil
          end
        end
        { private: priv, local_subrs: subrs }
      end

      # ----------------------------------------------------------------
      # CFF2 entry
      # ----------------------------------------------------------------

      def verify_cff2(raw)
        cff = Tables::Cff2.read(raw)
        sources = cff2_sources(cff)
        sources.each_with_index do |source, idx|
          validate_private_dict(source[:private],
                                "CFF2 FD[#{idx}] Private DICT")
        end

        charstrings = cff.charstrings_index(0)
        unless charstrings
          add_finding(:error, "CFF2 table has no CharStrings INDEX", "CFF2")
          return
        end

        items = charstrings.to_a
        items.each_with_index do |bytes, gid|
          next if bytes.nil? || bytes.empty?

          fd = cff.fd_select ? cff.fd_select[gid].to_i : 0
          source = sources[fd] || sources[0]
          verify_charstring(
            bytes,
            label: "CFF2 glyph[#{gid}]",
            cff2: true,
            local_subrs: source && source[:local_subrs],
            global_subrs: cff.global_subrs,
            region_count: cff2_region_count(cff),
          )
        end
      rescue StandardError => e
        add_finding(:error,
                    "CFF2 table could not be verified: #{e.class}: #{e.message}",
                    "CFF2")
      end

      def cff2_sources(cff)
        raw = cff.raw_data
        cff.font_dicts.map do |fd|
          parse_private_source(raw, fd[Tables::Cff2::PRIVATE_OPERATOR],
                               cff2: true, var_store: cff.var_store) ||
            { private: nil, local_subrs: nil }
        end
      rescue StandardError
        [{ private: nil, local_subrs: nil }]
      end

      def cff2_region_count(cff)
        store = cff.var_store
        return 0 unless store

        store.regions.first&.length.to_i
      rescue StandardError
        0
      end

      # ----------------------------------------------------------------
      # Private DICT hint parameter validation
      # ----------------------------------------------------------------

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize, Metrics/CyclomaticComplexity
      def validate_private_dict(priv, label)
        return unless priv

        hash = priv.raw_hash
        check_pairs(decode_deltas(hash[:blue_values]), label, "BlueValues", 14)
        check_pairs(decode_deltas(hash[:other_blues]), label, "OtherBlues", 10)
        check_pairs(decode_deltas(hash[:family_blues]), label, "FamilyBlues",
                    14)
        check_pairs(decode_deltas(hash[:family_other_blues]), label,
                    "FamilyOtherBlues", 10)
        check_stem_snaps(decode_deltas(hash[:stem_snap_h]), label,
                         "StemSnapH")
        check_stem_snaps(decode_deltas(hash[:stem_snap_v]), label,
                         "StemSnapV")
        check_positive_scalar(hash[:std_hw], label, "StdHW")
        check_positive_scalar(hash[:std_vw], label, "StdVW")
        check_blue_scale(hash[:blue_scale], label)
        check_non_negative(hash[:blue_shift], label, "BlueShift")
        check_non_negative(hash[:blue_fuzz], label, "BlueFuzz")
        check_language_group(hash[:language_group], label)
        check_force_bold(hash[:force_bold], label)
        if hash[:subrs].is_a?(Numeric) && hash[:subrs].negative?
          add_finding(:error, "#{label}: Subrs offset is negative (#{hash[:subrs]})",
                      "#{label} subrs")
        end
      rescue StandardError => e
        add_finding(:error,
                    "#{label} could not be parsed: #{e.class}: #{e.message}",
                    label)
      end

      # BlueValues/OtherBlues/FamilyBlues/FamilyOtherBlues/StemSnapH/V are
      # delta-encoded in CFF Private DICTs: the first operand is absolute and
      # every following operand is a delta from the previous value.
      def decode_deltas(values)
        return nil if values.nil?

        values = [values] if values.is_a?(Numeric)
        return values unless values.is_a?(Array)

        total = 0
        values.map do |value|
          next value unless value.is_a?(Numeric)

          total += value
          total
        end
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize
      def check_pairs(values, label, name, max)
        return if values.nil?

        values = [values] if values.is_a?(Numeric)
        unless values.is_a?(Array)
          add_finding(:error, "#{label}: #{name} must be a number array",
                      "#{label} #{name}")
          return
        end
        if values.length.odd?
          add_finding(:error,
                      "#{label}: #{name} has odd length #{values.length} " \
                      "(must be pairs)",
                      "#{label} #{name}")
        end
        if values.length > max
          add_finding(:error,
                      "#{label}: #{name} has #{values.length} entries " \
                      "(maximum #{max})",
                      "#{label} #{name}")
        end
        values.each_slice(2) do |pair|
          next unless pair.size == 2 && pair.all?(Numeric)
          next if pair[0] <= pair[1]

          add_finding(:error,
                      "#{label}: #{name} pair [#{pair.join(', ')}] is not " \
                      "ascending",
                      "#{label} #{name}")
        end
      end

      def check_stem_snaps(values, label, name)
        return if values.nil?

        values = [values] if values.is_a?(Numeric)
        unless values.is_a?(Array)
          add_finding(:error, "#{label}: #{name} must be a number array",
                      "#{label} #{name}")
          return
        end
        if values.length > 12
          add_finding(:error,
                      "#{label}: #{name} has #{values.length} entries " \
                      "(maximum 12)",
                      "#{label} #{name}")
        end
        if values.any? { |v| v.is_a?(Numeric) && v <= 0 }
          add_finding(:error, "#{label}: #{name} contains non-positive width",
                      "#{label} #{name}")
        end
      end

      def check_positive_scalar(value, label, name)
        return if value.nil?
        return if value.is_a?(Numeric) && value.positive?

        add_finding(:error,
                    "#{label}: #{name} must be positive (got #{value.inspect})",
                    "#{label} #{name}")
      end

      def check_blue_scale(value, label)
        return if value.nil?

        unless value.is_a?(Numeric) && value.positive?
          add_finding(:error,
                      "#{label}: BlueScale must be positive (got #{value.inspect})",
                      "#{label} BlueScale")
          return
        end
        return unless value > 1.0

        add_finding(:warning,
                    "#{label}: BlueScale #{value} exceeds 1.0",
                    "#{label} BlueScale")
      end

      def check_non_negative(value, label, name)
        return if value.nil?
        return if value.is_a?(Numeric) && value >= 0

        add_finding(:error,
                    "#{label}: #{name} must be non-negative (got #{value.inspect})",
                    "#{label} #{name}")
      end

      def check_language_group(value, label)
        return if value.nil? || [0, 1].include?(value)

        add_finding(:error,
                    "#{label}: LanguageGroup must be 0 or 1 (got #{value.inspect})",
                    "#{label} LanguageGroup")
      end

      def check_force_bold(value, label)
        return if value.nil? || [0, 1].include?(value)

        add_finding(:error,
                    "#{label}: ForceBold must be 0 or 1 (got #{value.inspect})",
                    "#{label} ForceBold")
      end

      # ----------------------------------------------------------------
      # CharString traversal
      # ----------------------------------------------------------------

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize
      def verify_charstring(bytes, label:, cff2:, local_subrs:, global_subrs:,
                            region_count:)
        max_stack = cff2 ? MAX_STACK_CFF2 : MAX_STACK_CFF1
        state = RunState.new(
          stack: [], stems: 0, width_seen: cff2, steps: 0, done: false,
          vsindex: 0, local_subrs: local_subrs, global_subrs: global_subrs,
          label: label, cff2: cff2, region_count: region_count
        )
        frames = [Frame.new(bytes: bytes.b, pos: 0, kind: :charstring,
                            index: nil, active_key: nil)]
        run_frames(frames, state, max_stack, 0)
      rescue StandardError => e
        add_finding(:error,
                    "#{label} could not be verified: #{e.class}: #{e.message}",
                    label)
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize, Metrics/CyclomaticComplexity
      def run_frames(frames, state, max_stack, depth)
        while frames.any? && !state.done
          frame = frames.last
          if frame.pos >= frame.bytes.bytesize
            if frame.kind == :subr
              add_finding(:error,
                          "subroutine #{frame.index} fell off end without return",
                          location(state, frame))
              frames.pop
              next
            end
            add_finding(:warning, "charstring ends without endchar",
                        location(state, frame))
            break
          end

          state.steps += 1
          if state.steps > @limits[:steps]
            add_finding(:warning,
                        "charstring analysis step limit " \
                        "(#{@limits[:steps]}) reached",
                        location(state, frame))
            break
          end

          start_pos = frame.pos
          byte = frame.bytes.getbyte(frame.pos)
          if type2_number_byte?(byte)
            value, consumed = read_number(frame.bytes, frame.pos)
            unless value
              add_finding(:error, "truncated number in charstring",
                          location(state, frame))
              break
            end
            frame.pos += consumed
            state.stack << value
            if state.stack.length > max_stack
              add_finding(:error,
                          "operand stack exceeds #{max_stack} entries",
                          location(state, frame, start_pos))
              state.stack = state.stack.last(max_stack)
            end
            next
          end

          frame.pos += 1
          opcode = byte
          if opcode == 12
            second = frame.bytes.getbyte(frame.pos)
            if second.nil?
              add_finding(:error, "truncated escaped charstring operator",
                          location(state, frame, start_pos))
              break
            end
            frame.pos += 1
            handle_escape(state, frame, second, start_pos)
            next
          end

          handle_main_operator(state, frames, frame, opcode, max_stack, start_pos)
        end
      end

      def type2_number_byte?(byte)
        byte == 28 || byte == 255 || byte >= 32
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize, Metrics/CyclomaticComplexity
      def read_number(bytes, pos)
        byte = bytes.getbyte(pos)
        case byte
        when 28
          return [nil, 0] if pos + 3 > bytes.bytesize

          val = bytes.byteslice(pos + 1, 2).unpack1("s>")
          [val, 3]
        when 255
          return [nil, 0] if pos + 5 > bytes.bytesize

          val = bytes.byteslice(pos + 1, 4).unpack1("l>")
          [val / 65_536.0, 5]
        when 32..246
          [byte - 139, 1]
        when 247..250
          return [nil, 0] if pos + 2 > bytes.bytesize

          val = ((byte - 247) * 256) + bytes.getbyte(pos + 1) + 108
          [val, 2]
        when 251..254
          return [nil, 0] if pos + 2 > bytes.bytesize

          val = -((byte - 251) * 256) - bytes.getbyte(pos + 1) - 108
          [val, 2]
        else
          [nil, 0]
        end
      end

      # Executes one main (non-escaped) charstring operator.
      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
      def handle_main_operator(state, frames, frame, opcode, max_stack, start_pos)
        case opcode
        when 1, 3, 18, 23
          handle_stem_operator(state, frame, opcode, start_pos)
        when 19, 20
          handle_mask_operator(state, frame, opcode, start_pos)
        when 10, 29
          handle_subr_call(state, frames, frame, opcode, start_pos)
        when 11
          if frames.size == 1
            add_finding(:error, "return outside subroutine",
                        location(state, frame, start_pos))
            state.done = true
          else
            frames.pop
          end
        when 14
          finish_charstring(state, frame, start_pos)
        when 4, 21, 22
          handle_moveto(state, frame, opcode, start_pos)
        when 5, 6, 7, 8, 24, 25, 26, 27, 30, 31
          state.stack.clear
        when 15
          handle_vsindex(state, frame, start_pos) if state.cff2
        when 16
          handle_blend(state, frame, start_pos) if state.cff2
        else
          add_finding(:error,
                      "unknown charstring operator #{opcode}",
                      location(state, frame, start_pos))
          state.stack.clear
        end
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize
      def handle_stem_operator(state, frame, opcode, start_pos)
        args = consume_stem_operands(state, frame, opcode, start_pos)
        state.stems += args / 2 if args >= 2
        if state.stems > MAX_STEMS
          add_finding(:error,
                      "stem hint count #{state.stems} exceeds CFF maximum " \
                      "#{MAX_STEMS}",
                      location(state, frame, start_pos))
        end
      end

      # Stem operators consume the whole operand stack. On the first stack
      # clearing operation an odd operand is the optional glyph width.
      def consume_stem_operands(state, frame, opcode, start_pos)
        count = state.stack.length
        state.stack.clear
        if !state.width_seen && count.odd?
          state.width_seen = true
          count -= 1
        elsif !state.width_seen
          state.width_seen = true
        end
        state.width_seen = true
        if count.odd? || count.negative?
          add_finding(:error,
                      "stem operator #{stem_name(opcode)} has " \
                      "#{count} coordinate operand(s) (must be pairs)",
                      location(state, frame, start_pos))
          return 0
        end
        count
      end

      def stem_name(opcode)
        { 1 => "hstem", 3 => "vstem", 18 => "hstemhm", 23 => "vstemhm" }[opcode]
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize
      def handle_mask_operator(state, frame, opcode, start_pos)
        if state.stack.empty?
          state.width_seen = true
        else
          count = consume_stem_operands(state, frame, opcode, start_pos)
          state.stems += count / 2 if count >= 2
          if state.stems > MAX_STEMS
            add_finding(:error,
                        "stem hint count #{state.stems} exceeds CFF maximum " \
                        "#{MAX_STEMS}",
                        location(state, frame, start_pos))
          end
        end
        if state.stems.zero?
          add_finding(:error,
                      "#{opcode == 19 ? 'hintmask' : 'cntrmask'} used with no " \
                      "stem hints",
                      location(state, frame, start_pos))
          return
        end
        mask_bytes = (state.stems + 7) / 8
        if frame.pos + mask_bytes > frame.bytes.bytesize
          add_finding(:error,
                      "truncated #{opcode == 19 ? 'hintmask' : 'cntrmask'}: " \
                      "needs #{mask_bytes} mask byte(s), got " \
                      "#{frame.bytes.bytesize - frame.pos}",
                      location(state, frame, start_pos))
          frame.pos = frame.bytes.bytesize
          return
        end
        frame.pos += mask_bytes
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize, Metrics/CyclomaticComplexity
      def handle_subr_call(state, frames, frame, opcode, start_pos)
        index = state.stack.pop
        kind = opcode == 10 ? :local : :global
        subrs = kind == :local ? state.local_subrs : state.global_subrs
        unless index.is_a?(Integer)
          add_finding(:warning,
                      "#{kind} subr index is not statically known",
                      location(state, frame, start_pos))
          state.stack.clear
          return
        end
        unless subrs
          add_finding(:error,
                      "#{kind == :local ? 'callsubr' : 'callgsubr'} used but " \
                      "#{kind} subrs are missing",
                      location(state, frame, start_pos))
          state.stack.clear
          return
        end
        bias = subr_bias(subrs.count)
        resolved = index + bias
        if resolved.negative? || resolved >= subrs.count
          add_finding(:error,
                      "#{kind} subr index #{index} out of range " \
                      "(#{subrs.count} #{kind} subrs, bias #{bias})",
                      location(state, frame, start_pos))
          state.stack.clear
          return
        end
        if frames.length > @limits[:subr_depth]
          add_finding(:error,
                      "subroutine call depth limit " \
                      "(#{@limits[:subr_depth]}) exceeded",
                      location(state, frame, start_pos))
          state.done = true
          return
        end
        key = [kind, resolved]
        if frames.any? { |f| f.active_key == key }
          add_finding(:error,
                      "recursive subroutine call to #{kind} subr #{resolved}",
                      location(state, frame, start_pos))
          state.done = true
          return
        end
        data = subrs[resolved]
        unless data && !data.empty?
          add_finding(:error,
                      "#{kind} subr #{resolved} is empty or unreadable",
                      location(state, frame, start_pos))
          state.stack.clear
          return
        end
        frames << Frame.new(bytes: data.b, pos: 0, kind: :subr,
                            index: resolved, active_key: key)
      end

      def subr_bias(count)
        if count < 1240 then 107
        elsif count < 33_900 then 1131
        else 32_768
        end
      end

      def handle_moveto(state, frame, opcode, start_pos)
        count = state.stack.length
        state.stack.clear
        valid = case opcode
                when 4, 22 then count == 1 || (count == 2 && !state.width_seen)
                else count == 2 || (count == 3 && !state.width_seen)
                end
        unless valid
          name = { 4 => "vmoveto", 21 => "rmoveto", 22 => "hmoveto" }[opcode]
          add_finding(:error,
                      "#{name} has unexpected operand count #{count}",
                      location(state, frame, start_pos))
        end
        state.width_seen = true
      end

      def finish_charstring(state, frame, start_pos)
        count = state.stack.length
        state.stack.clear
        if state.cff2
          if count.positive?
            add_finding(:error,
                        "CFF2 endchar has #{count} unexpected operand(s)",
                        location(state, frame, start_pos))
          end
        elsif count > 5 || [2, 3].include?(count)
          add_finding(:error,
                      "endchar has unexpected operand count #{count}",
                      location(state, frame, start_pos))
        end
        state.done = true
      end

      def handle_vsindex(state, frame, start_pos)
        arg = state.stack.pop
        return if arg.is_a?(Integer) && !arg.negative?

        add_finding(:error,
                    "CFF2 vsindex requires a non-negative integer operand",
                    location(state, frame, start_pos))
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize
      def handle_blend(state, frame, start_pos)
        count = state.stack.last
        unless count.is_a?(Integer) && count.positive?
          add_finding(:error,
                      "CFF2 blend requires a positive count as its last operand",
                      location(state, frame, start_pos))
          state.stack.clear
          return
        end
        regions = state.region_count.to_i
        needed = count * (regions + 1) + 1
        if state.stack.length < needed
          add_finding(:error,
                      "CFF2 blend needs #{needed} operand(s), stack has " \
                      "#{state.stack.length}",
                      location(state, frame, start_pos))
          state.stack.clear
          return
        end
        state.stack.pop(needed)
        state.stack.concat(Array.new(count, :unknown))
      end

      # rubocop:disable-next Metrics/MethodLength, Metrics/AbcSize, Metrics/CyclomaticComplexity
      def handle_escape(state, frame, second, start_pos)
        effect = {
          3 => [-2, 1], 4 => [-2, 1], 5 => [-1, 1], 9 => [-1, 1],
          10 => [-2, 1], 11 => [-2, 1], 12 => [-2, 1], 14 => [-1, 1],
          15 => [-2, 1], 18 => [-1, 0], 20 => [-2, 0], 21 => [-1, 1],
          22 => [-4, 1], 23 => [0, 1], 24 => [-2, 1], 26 => [-1, 1],
          27 => [-1, 2], 28 => [-2, 2], 29 => [-1, 1]
        }[second]
        unless effect
          case second
          when 34
            check_flex_operands(state, frame, second, 7, start_pos)
          when 35
            check_flex_operands(state, frame, second, 13, start_pos)
          when 36
            check_flex_operands(state, frame, second, 9, start_pos)
          when 37
            check_flex_operands(state, frame, second, 11, start_pos)
          when 30
            pop_stack(state, 2) if state.stack.length >= 2
          else
            add_finding(:error,
                        "unknown escaped charstring operator 12 #{second}",
                        location(state, frame, start_pos))
            state.stack.clear
          end
          return
        end
        pop_count, push_count = effect
        if state.stack.length < pop_count
          add_finding(:error,
                      "charstring operator 12 #{second} operand underflow",
                      location(state, frame, start_pos))
          state.stack.clear
          return
        end
        state.stack.pop(pop_count)
        push_count.times { state.stack << :unknown }
      end

      def check_flex_operands(state, frame, opcode, expected, start_pos)
        if state.stack.length < expected
          add_finding(:error,
                      "flex operator 12 #{opcode} needs #{expected} operands, " \
                      "got #{state.stack.length}",
                      location(state, frame, start_pos))
        end
        state.stack.clear
      end

      def pop_stack(state, count)
        return if state.stack.length < count

        state.stack.pop(count)
      end

      # ----------------------------------------------------------------
      # Findings
      # ----------------------------------------------------------------

      def location(state, frame, pos = nil)
        offset = pos || frame.pos
        if frame.kind == :subr
          "#{state.label} subr#{frame.index}@0x#{format('%04X', offset)}"
        else
          "#{state.label}@0x#{format('%04X', offset)}"
        end
      end

      def add_finding(severity, message, loc)
        key = [severity, message, loc]
        return if @finding_keys.key?(key)
        return if @findings.length >= @limits[:findings]

        @finding_keys[key] = true
        @findings << Finding.new(severity: severity.to_s, message: message,
                                 location: loc)
      end
    end
  end
end
