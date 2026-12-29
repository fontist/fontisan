# frozen_string_literal: true

require "stringio"

module Fontisan
  module Subset
    module TableStrategy
      # Native CFF (version 1) subsetter strategy.
      #
      # Rebuilds the CFF table from its binary structures instead of routing
      # through the UFO model: CharStrings are copied verbatim (so hints and
      # subroutine calls are preserved), Global/Local Subr INDEXes and the
      # String INDEX are preserved, the Charset is rebuilt for the new glyph
      # order, Private DICTs (with their Local Subrs) are relocated intact,
      # and CID-keyed fonts keep their FDArray/FDSelect (FDSelect filtered to
      # the subset). Top DICT / Font DICT operators that reference relocated
      # structures are re-encoded with fixed-size int32 operands so the size
      # of each DICT is stable across layout passes; every other operator is
      # copied from the source bytes verbatim.
      class Cff
        TAG = "CFF "
        OP_CHARSET = 15
        OP_ENCODING = 16
        OP_CHARSTRINGS = 17
        OP_PRIVATE = 18
        OP_SUBRS = 19
        OP_ROS = [12, 30].freeze
        OP_FDARRAY = [12, 36].freeze
        OP_FDSELECT = [12, 37].freeze
        PREDEFINED_CHARSETS = [0, 1, 2].freeze
        MAX_ITERATIONS = 8

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          raw = RawBytes.fetch(context, TAG, table)
          Native.new(raw, context.mapping).subset
        rescue Fontisan::SubsettingError
          raise
        rescue StandardError => e
          raise Fontisan::SubsettingError, "#{TAG}: #{e.message}"
        end

        # Re-parse assembled CFF bytes and verify their structure against
        # +num_glyphs+ (CharStrings count, charset IDs, FDArray/FDSelect,
        # Private DICT / local subrs bounds).
        def self.validate(data, num_glyphs:, tag: TAG)
          _ = tag
          mapping = Fontisan::Subset::GlyphMapping.new((0...num_glyphs).to_a)
          Native.new(data, mapping).validate(num_glyphs)
        rescue Fontisan::SubsettingError
          raise
        rescue StandardError => e
          raise Fontisan::SubsettingError, "#{TAG}: #{e.message}"
        end

        # @api internal
        class Native
          def initialize(raw, mapping)
            @raw = raw
            @mapping = mapping
          end

          def subset
            parse_source
            build_sections
            assemble
          rescue Fontisan::CorruptedTableError => e
            raise Fontisan::SubsettingError, "#{TAG}: #{e.message}"
          end

          def validate(expected_num_glyphs)
            parse_source
            if @source_count != expected_num_glyphs
              RawBytes.fail!(TAG, "CharStrings count #{@source_count} != numGlyphs #{expected_num_glyphs}")
            end
            validate_charset_ids!
          rescue Fontisan::CorruptedTableError => e
            raise Fontisan::SubsettingError, "#{TAG}: #{e.message}"
          end

          private

          # ---------- source parsing ----------

          def parse_source
            RawBytes.fail!(TAG, "table too short") if @raw.bytesize < 4
            @hdr_size = @raw.getbyte(2)
            @major = @raw.getbyte(0)
            RawBytes.fail!(TAG, "unsupported CFF major version #{@major}") unless @major == 1
            if @hdr_size < 4 || @hdr_size > @raw.bytesize
              RawBytes.fail!(TAG, "invalid header size #{@hdr_size}")
            end
            @header_bytes = @raw.byteslice(0, @hdr_size)

            pos = @hdr_size
            @name_start = pos
            @name_index = read_index(pos)
            pos += @name_index.total_size
            @top_dict_start = pos
            @top_dict_index = read_index(pos)
            pos += @top_dict_index.total_size
            @string_start = pos
            @string_index = read_index(pos)
            pos += @string_index.total_size
            @gsubr_start = pos
            @gsubr_index = read_index(pos)

            unless @name_index.count == 1 && @top_dict_index.count == 1
              RawBytes.fail!(TAG,
                             "expected exactly one font in CFF (Name INDEX count #{@name_index.count}, " \
                             "Top DICT count #{@top_dict_index.count})")
            end

            @top_entries = RawBytes.dict_entries(@top_dict_index[0], TAG)
            @cid = !find_entry(@top_entries, OP_ROS).nil?

            cs_entry = require_entry(OP_CHARSTRINGS)
            @source_charstrings_off = single_int(cs_entry, "CharStrings")
            @source_charstrings = read_index(@source_charstrings_off)
            @source_count = @source_charstrings.count
            RawBytes.fail!(TAG, "CharStrings INDEX is empty") if @source_count.zero?

            @mapping.old_ids.each do |old_gid|
              if old_gid >= @source_count
                RawBytes.fail!(TAG, "glyph #{old_gid} >= source glyph count #{@source_count}")
              end
            end

            @old_by_new = Array.new(@mapping.size) { |new_gid| @mapping.old_id(new_gid) }
            charset_val = find_entry(@top_entries, OP_CHARSET)
            @source_charset_ids = parse_charset(charset_val ? single_int(charset_val, "charset") : 0)

            parse_private_and_fdarray
            parse_fdselect
          end

          def read_index(offset)
            if offset.nil? || offset.negative? || offset >= @raw.bytesize
              RawBytes.fail!(TAG, "INDEX offset #{offset.inspect} outside table")
            end

            io = StringIO.new(@raw)
            io.set_encoding(Encoding::BINARY)
            io.seek(offset)
            Tables::Cff::Index.new(io, start_offset: offset)
          end

          def find_entry(entries, operator)
            entries.reverse.find { |entry| entry.operator == operator }
          end

          def require_entry(operator, name = "operator #{operator}")
            entry = find_entry(@top_entries, operator)
            RawBytes.fail!(TAG, "Top DICT is missing #{name}") unless entry
            entry
          end

          def single_int(entry, name)
            operands = entry.operands
            unless operands.size == 1 && operands.first.is_a?(Integer)
              RawBytes.fail!(TAG, "#{name} expects one integer operand")
            end
            operands.first
          end

          def pair_ints(entry, name)
            operands = entry.operands
            unless operands.size == 2 && operands.all?(Integer)
              RawBytes.fail!(TAG, "#{name} expects two integer operands")
            end
            operands
          end

          # ---------- charset ----------

          def parse_charset(charset_val)
            if PREDEFINED_CHARSETS.include?(charset_val)
              RawBytes.fail!(TAG, "CID-keyed CFF cannot use a predefined charset") if @cid
              return predefined_charset_ids(charset_val)
            end

            validate_charset_offset(charset_val)
            format = RawBytes.u8(@raw, charset_val, TAG)
            need = @source_count - 1
            ids = [0]
            case format
            when 0
              RawBytes.fail!(TAG, "charset runs past table") if charset_val + 1 + (need * 2) > @raw.bytesize
              need.times do |i|
                ids << RawBytes.u16(@raw, charset_val + 1 + (i * 2), TAG)
              end
            when 1, 2
              pos = charset_val + 1
              while ids.size <= need
                first = RawBytes.u16(@raw, pos, TAG)
                if format == 1
                  n_left = RawBytes.u8(@raw, pos + 2, TAG)
                  pos += 3
                else
                  n_left = RawBytes.u16(@raw, pos + 2, TAG)
                  pos += 4
                end
                if ids.size + n_left > need
                  RawBytes.fail!(TAG, "charset range exceeds glyph count")
                end
                (0..n_left).each { |k| ids << first + k }
              end
              RawBytes.fail!(TAG, "charset runs past table") if pos > @raw.bytesize
            else
              RawBytes.fail!(TAG, "unsupported charset format #{format}")
            end
            ids
          end

          def validate_charset_ids!
            return if @cid

            @source_charset_ids.each_with_index do |sid, gid|
              next if gid.zero?

              if sid > 390 && sid - 391 >= @string_index.count
                RawBytes.fail!(TAG, "glyph #{gid} charset SID #{sid} outside String INDEX")
              end
            end
          end

          def validate_charset_offset(offset)
            if offset.negative? || offset >= @raw.bytesize
              RawBytes.fail!(TAG, "charset offset #{offset} outside table")
            end
          end

          def predefined_charset_ids(value)
            names = case value
                    when 0 then Tables::Cff::StandardStrings::LIST[0, 229]
                    when 1 then Tables::Cff::ExpertCharsets::EXPERT
                    when 2 then Tables::Cff::ExpertCharsets::EXPERT_SUBSET
                    end
            if @source_count > names.size
              RawBytes.fail!(TAG, "predefined charset #{value} has #{names.size} glyphs, " \
                                  "source has #{@source_count}")
            end
            names[0, @source_count].each_with_index.map do |name, gid|
              next 0 if gid.zero?

              sid = Tables::Cff::StandardStrings::LIST.index(name)
              RawBytes.fail!(TAG, "glyph name #{name.inspect} is not a standard string") if sid.nil?
              sid
            end
          end

          def new_charset_bytes
            ids = Array.new(@mapping.size) do |new_gid|
              old_gid = @old_by_new[new_gid]
              if new_gid.zero?
                0
              else
                (old_gid ? @source_charset_ids[old_gid] : 0)
              end
            end
            entries = ids[1..] || []
            out = String.new(encoding: Encoding::BINARY)
            out << [2].pack("C")
            i = 0
            while i < entries.size
              first = entries[i]
              run = 1
              while i + run < entries.size && entries[i + run] == first + run && run < 0xFFFF
                run += 1
              end
              RawBytes.p16(out, first, TAG)
              RawBytes.p16(out, run - 1, TAG)
              i += run
            end
            out
          end

          # ---------- private DICT / FDArray / FDSelect ----------

          def parse_private_and_fdarray
            @blocks = []
            @block_keys = {}
            @top_private = nil
            private_entry = find_entry(@top_entries, OP_PRIVATE)
            if private_entry
              size, offset = pair_ints(private_entry, "Private")
              @top_private = { size: size, block: add_block(size, offset) }
            end

            if @cid
              fdarray_entry = require_entry(OP_FDARRAY, "FDArray")
              @source_fdarray_off = single_int(fdarray_entry, "FDArray")
              fd_index = read_index(@source_fdarray_off)
              if fd_index.count.zero?
                RawBytes.fail!(TAG, "FDArray INDEX is empty")
              end
              if fd_index.count > 256
                RawBytes.fail!(TAG, "FDArray has #{fd_index.count} Font DICTs (CFF1 supports at most 256)")
              end
              @font_dicts = fd_index.to_a.map do |data|
                entries = RawBytes.dict_entries(data, TAG)
                priv = find_entry(entries, OP_PRIVATE)
                block = nil
                size = nil
                if priv
                  size, offset = pair_ints(priv, "Font DICT Private")
                  block = add_block(size, offset)
                end
                { entries: entries, priv_size: size, block: block }
              end
            else
              @font_dicts = []
            end
          end

          # Add (or reuse) a Private DICT block. The block contains the
          # Private DICT bytes plus the Local Subr INDEX located at the
          # Subrs offset relative to the Private DICT start, so relocating
          # the block keeps both the Private DICT and the Subrs offset valid.
          def add_block(size, offset)
            if size.negative? || offset.negative? || offset + size > @raw.bytesize
              RawBytes.fail!(TAG, "Private DICT [#{offset}, #{offset + size}) outside table")
            end
            key = [offset, size]
            return @block_keys[key] if @block_keys.key?(key)

            private_bytes = @raw.byteslice(offset, size)
            block = private_block_bytes(private_bytes, offset)
            index = @blocks.size
            @blocks << block
            @block_keys[key] = index
            index
          end

          def private_block_bytes(private_bytes, private_offset)
            entries = RawBytes.dict_entries(private_bytes, TAG)
            subrs_entry = find_entry(entries, OP_SUBRS)
            return private_bytes unless subrs_entry

            subrs_offset = single_int(subrs_entry, "Subrs")
            return private_bytes if subrs_offset.zero?

            RawBytes.fail!(TAG, "negative Subrs offset #{subrs_offset}") if subrs_offset.negative?

            subrs_abs = private_offset + subrs_offset
            subrs_index = read_index(subrs_abs)
            total = subrs_index.total_size
            if subrs_abs + total > @raw.bytesize
              RawBytes.fail!(TAG, "Local Subr INDEX runs past table")
            end
            @raw.byteslice(private_offset, (subrs_abs + total) - private_offset)
          end

          def parse_fdselect
            @fdselect_bytes = nil
            return unless @cid

            fdselect_entry = find_entry(@top_entries, OP_FDSELECT)
            return unless fdselect_entry

            offset = single_int(fdselect_entry, "FDSelect")
            assignments = Tables::Cff::FdSelect.read(@raw, offset, @source_count)
            assignments.each do |fd|
              if fd >= @font_dicts.size
                RawBytes.fail!(TAG, "FDSelect index #{fd} >= FDArray size #{@font_dicts.size}")
              end
            end
            new_assign = @old_by_new.map { |old_gid| old_gid ? assignments[old_gid] : 0 }
            @fdselect_bytes = build_fdselect(new_assign)
          end

          def build_fdselect(assignments)
            if assignments.any? { |fd| fd > 255 }
              RawBytes.fail!(TAG, "FDSelect index exceeds 255")
            end
            out = String.new(encoding: Encoding::BINARY)
            out << [0].pack("C")
            out << assignments.pack("C*")
            out
          end

          # ---------- rebuilding ----------

          def build_sections
            @name_bytes = @raw.byteslice(@name_start, @name_index.total_size)
            @string_bytes = @raw.byteslice(@string_start, @string_index.total_size)
            @gsubr_bytes = @raw.byteslice(@gsubr_start, @gsubr_index.total_size)
            @charset_bytes = new_charset_bytes

            items = Array.new(@mapping.size) do |new_gid|
              old_gid = @old_by_new[new_gid]
              next "\x0e".b unless old_gid

              item = @source_charstrings[old_gid]
              RawBytes.fail!(TAG, "CharStrings INDEX missing glyph #{old_gid}") if item.nil?
              item.b
            end
            RawBytes.fail!(TAG, "glyph count exceeds 65535") if items.size > 0xFFFF
            @charstrings_bytes = Tables::Cff::IndexBuilder.build(items)
          end

          def encode_override_entry(operator, operands)
            out = String.new(encoding: Encoding::BINARY)
            operands.each { |v| out << RawBytes.encode_dict_int32(v) }
            out << RawBytes.encode_dict_operator(operator)
            out
          end

          def build_dict(entries, overrides, additions = [])
            out = String.new(encoding: Encoding::BINARY)
            seen = {}
            entries.each do |entry|
              if overrides.key?(entry.operator)
                out << encode_override_entry(entry.operator, overrides[entry.operator])
                seen[entry.operator] = true
              else
                out << entry.raw
              end
            end
            additions.each do |operator, operands|
              next if overrides.key?(operator) && !seen[operator].nil?

              unless seen[operator] || entries.any? { |e| e.operator == operator }
                out << encode_override_entry(operator, operands)
              end
            end
            out
          end

          def build_fdarray_bytes(private_offsets)
            dicts = @font_dicts.map do |fd|
              overrides = {}
              if fd[:block]
                overrides[OP_PRIVATE] = [fd[:priv_size], private_offsets[fd[:block]]]
              end
              build_dict(fd[:entries], overrides)
            end
            Tables::Cff::IndexBuilder.build(dicts)
          end

          def top_overrides(offsets)
            overrides = {
              OP_CHARSET => [offsets[:charset]],
              OP_CHARSTRINGS => [offsets[:charstrings]],
            }
            if find_entry(@top_entries, OP_ENCODING)
              overrides[OP_ENCODING] = [0]
            end
            if @top_private
              overrides[OP_PRIVATE] = [@top_private[:size],
                                       offsets[:blocks][@top_private[:block]]]
            end
            if @cid
              overrides[OP_FDARRAY] = [offsets[:fdarray]]
              overrides[OP_FDSELECT] = [offsets[:fdselect]] if @fdselect_bytes
            end
            overrides
          end

          def build_top_dict_bytes(offsets)
            additions = []
            additions << [OP_CHARSET, [offsets[:charset]]] unless find_entry(@top_entries, OP_CHARSET)
            build_dict(@top_entries, top_overrides(offsets), additions)
          end

          def assemble
            placeholder = { charset: 0, charstrings: 0,
                            blocks: Array.new(@blocks.size, 0) }
            placeholder[:fdarray] = 0 if @cid
            placeholder[:fdselect] = 0 if @fdselect_bytes

            top_data = build_top_dict_bytes(placeholder)
            top_index_size = Tables::Cff::IndexBuilder.build([top_data]).bytesize
            fdarray_placeholder = @cid ? build_fdarray_bytes(placeholder[:blocks]) : nil

            offsets = {}
            prev_top_size = nil
            MAX_ITERATIONS.times do
              pos = @hdr_size + @name_bytes.bytesize + top_index_size +
                @string_bytes.bytesize + @gsubr_bytes.bytesize
              offsets[:charset] = pos
              pos += @charset_bytes.bytesize
              if @cid
                offsets[:fdarray] = pos
                pos += fdarray_placeholder.bytesize
              end
              if @fdselect_bytes
                offsets[:fdselect] = pos
                pos += @fdselect_bytes.bytesize
              end
              offsets[:charstrings] = pos
              pos += @charstrings_bytes.bytesize
              offsets[:blocks] = @blocks.map do |block|
                at = pos
                pos += block.bytesize
                at
              end

              top_data = build_top_dict_bytes(offsets)
              new_index_size = Tables::Cff::IndexBuilder.build([top_data]).bytesize
              break if new_index_size == top_index_size && prev_top_size == top_data.bytesize

              prev_top_size = top_data.bytesize
              top_index_size = new_index_size
            end

            top_index = Tables::Cff::IndexBuilder.build([top_data])
            fdarray_bytes = @cid ? build_fdarray_bytes(offsets[:blocks]) : nil
            if fdarray_bytes && fdarray_bytes.bytesize != fdarray_placeholder.bytesize
              RawBytes.fail!(TAG, "FDArray size changed after layout")
            end

            out = String.new(encoding: Encoding::BINARY)
            out << @header_bytes
            out << @name_bytes
            out << top_index
            out << @string_bytes
            out << @gsubr_bytes
            out << @charset_bytes
            out << fdarray_bytes if @cid
            out << @fdselect_bytes if @fdselect_bytes
            out << @charstrings_bytes
            @blocks.each { |block| out << block }
            out
          end
        end
      end
    end
  end
end
