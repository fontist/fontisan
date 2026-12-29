# frozen_string_literal: true

require "stringio"

module Fontisan
  module Tables
    # Parser for the 'CFF2' (Compact Font Format 2) table
    #
    # CFF2 is used primarily in variable fonts with PostScript outlines.
    # Differences from CFF1:
    # - 5-byte header followed by the Top DICT and Global Subr INDEX
    # - INDEX counts are uint32
    # - no Name, String, Encoding or Charset INDEXes
    # - Font DICT INDEX (FDArray) and FDSelect map glyphs to Private DICTs
    # - charstrings use vsindex (15) and blend (16) for variations
    #
    # Reference: Adobe Technical Note #5177 (CFF2)
    #
    # @example Reading a CFF2 table
    #   data = font.table_data("CFF2")
    #   cff2 = Fontisan::Tables::Cff2.read(data)
    #   num_glyphs = cff2.glyph_count
    class Cff2 < Binary::BaseRecord
      extend Registered

      register_tag "CFF2"
      # Inner namespace autoloads — declared here so Cff2::* constants
      # resolve on first reference without require_relative.
      autoload :BlendOperator, "fontisan/tables/cff2/blend_operator"
      autoload :BlendState, "fontisan/tables/cff2/blend_state"
      autoload :CharstringParser, "fontisan/tables/cff2/charstring_parser"
      autoload :FdSelect, "fontisan/tables/cff2/fd_select"
      autoload :Header, "fontisan/tables/cff2/header"
      autoload :Index, "fontisan/tables/cff2/index"
      autoload :IndexBuilder, "fontisan/tables/cff2/index_builder"
      autoload :DictEncoder, "fontisan/tables/cff2/dict_encoder"
      autoload :OperandStack, "fontisan/tables/cff2/operand_stack"
      autoload :PrivateDictBlendHandler,
               "fontisan/tables/cff2/private_dict_blend_handler"
      autoload :RegionMatcher, "fontisan/tables/cff2/region_matcher"
      autoload :TableBuilder, "fontisan/tables/cff2/table_builder"
      autoload :TableReader, "fontisan/tables/cff2/table_reader"
      autoload :VariationDataExtractor,
               "fontisan/tables/cff2/variation_data_extractor"
      autoload :VarStore, "fontisan/tables/cff2/var_store"

      HEADER_SIZE = 5
      CHARSTRINGS_OPERATOR = 17
      PRIVATE_OPERATOR = 18
      VSTORE_OPERATOR = 24
      FDARRAY_OPERATOR = [12, 36].freeze
      FDSELECT_OPERATOR = [12, 37].freeze
      # CFF2 Private DICT variation operators (DICT operator space).
      VSINDEX_OPERATOR = 22
      BLEND_OPERATOR = 23

      # CFF2 header structure
      class Cff2Header < Binary::BaseRecord
        uint8 :major_version
        uint8 :minor_version
        uint8 :header_size
        uint16 :top_dict_length

        # Check if version is valid
        #
        # @return [Boolean] True if version is 2.0
        def valid?
          major_version == 2 && minor_version.zero?
        end
      end

      # @return [Hash] Parsed Top DICT
      attr_reader :top_dict

      # @return [Cff2::Index, nil] Global Subr INDEX
      attr_reader :global_subrs

      # @return [Cff2::Index, nil] CharStrings INDEX
      def charstrings_index(_font_index = 0)
        parse unless @parsed
        @charstrings_index
      end

      # @return [Array<Hash>] Parsed Font DICTs (FDArray)
      attr_reader :font_dicts

      # @return [Array<Integer>, nil] FD index per glyph (FDSelect)
      attr_reader :fd_select

      # @return [VarStore, nil] Parsed VariationStore
      attr_reader :var_store

      # @return [Integer] Number of variation axes (from fvar or the store)
      def num_axes
        return @num_axes if @num_axes
        return @var_store.regions.first&.length || 0 if @parsed && @var_store

        0
      end

      # Read a CFF2 table from raw bytes or an IO.
      #
      # @param io [String, IO, nil] binary CFF2 table data
      # @return [Cff2]
      def self.read(io)
        cff2 = new
        return cff2 if io.nil?

        data = io.is_a?(String) ? io : io.read
        cff2.parse!(data)
        cff2
      end

      # Parse the CFF2 table from +data+ (or the stored raw data).
      #
      # @param data [String, nil] binary CFF2 table data
      # @return [self]
      def parse(data = nil)
        self.raw_data = data.b if data
        parse!(raw_data) unless @parsed
        self
      end

      # Parse the CFF2 table structure (header, Top DICT, Global Subr INDEX,
      # VarStore, CharStrings INDEX, FDArray and FDSelect).
      #
      # @param data [String] binary CFF2 table data
      # @return [self]
      def parse!(data)
        raise CorruptedTableError, "Failed to parse CFF2 table: empty data" if data.nil? || data.empty?

        self.raw_data = data.b
        @header = parse_header!
        @top_dict = parse_top_dict!
        @global_subrs = Cff2::Index.read(raw_data, @header.header_size + @header.top_dict_length)
        @var_store = parse_var_store!
        @charstrings_index = parse_charstrings_index!
        @font_dicts = parse_font_dicts!
        @fd_select = parse_fd_select!
        @parsed = true
        self
      rescue CorruptedTableError
        raise
      rescue StandardError => e
        raise CorruptedTableError, "Failed to parse CFF2 table: #{e.message}"
      end

      # Get the CFF2 header (parsing the table first if needed).
      #
      # @return [Cff2::Cff2Header, nil] Header structure
      def header
        parse unless @parsed
        @header
      end

      # Number of axes from the variation store when one is present, or the
      # externally supplied count.
      #
      # @param count [Integer] Number of axes (from fvar)
      def num_axes=(count)
        @num_axes = count
      end

      # Get glyph count from the parsed CharStrings INDEX (or the
      # externally-set value when the table was not parsed).
      #
      # @return [Integer] Number of glyphs
      def glyph_count
        return @charstrings_index.count if @parsed && @charstrings_index

        @glyph_count || 0
      end

      # Set glyph count (from maxp table)
      #
      # @param count [Integer] Number of glyphs
      def glyph_count=(count)
        @glyph_count = count
      end

      # Get the Private DICT of one Font DICT (normally index 0).
      #
      # @param index [Integer] Font DICT index
      # @param coords [Array<Float>, nil] normalized location for CFF2 blends
      # @param round_blends [Boolean] round blended values to integers
      # @return [Cff::PrivateDict, nil] Parsed Private DICT
      def private_dict(index = 0, coords: nil, round_blends: false)
        parse unless @parsed
        return nil unless @font_dicts[index]

        @private_dicts ||= {}
        key = [index, coords, round_blends]
        return @private_dicts[key] if @private_dicts.key?(key)

        @private_dicts[key] = parse_private_dict(
          @font_dicts[index], coords: coords, round_blends: round_blends
        )
      end

      # Get CharString for a specific glyph
      #
      # @param glyph_id [Integer] Glyph ID
      # @param blend_state [BlendState, nil] Blend state used for vsindex and
      #   blend operators (defaults to the default location)
      # @param coords [Array<Float>, nil] normalized location for CFF2 blends
      # @param blend_round [Boolean] round blended values to integers
      # @return [Cff::CharString, nil] Interpreted CharString or nil
      def charstring_for_glyph(glyph_id, blend_state: nil, coords: nil,
                               blend_round: false)
        parse unless @parsed
        return nil unless @charstrings_index
        return nil if glyph_id.negative? || glyph_id >= @charstrings_index.count

        charstring_data = @charstrings_index[glyph_id]
        return nil if charstring_data.nil?

        fd_index = @fd_select ? @fd_select[glyph_id].to_i : 0
        sources = font_sources(coords: coords, round_blends: blend_round)
        private_dict, subrs = sources[fd_index] || [nil, nil]
        Cff::CharString.new(
          charstring_data,
          private_dict,
          @global_subrs,
          subrs,
          cff2: true,
          blend_state: blend_state || BlendState.new(@var_store, coords),
          blend_round: blend_round,
        )
      end

      # Get all CharStrings
      #
      # @return [Array<Cff::CharString>] Array of parsed CharStrings
      def charstrings
        parse unless @parsed
        return [] unless @charstrings_index

        Array.new(@charstrings_index.count) do |glyph_id|
          charstring_for_glyph(glyph_id)
        end.compact
      end

      # Check if table is valid
      #
      # @return [Boolean] True if valid CFF2 table
      def valid?
        header&.valid? || false
      end

      private

      # Parse the CFF2 header and validate the Top DICT bounds.
      def parse_header!
        data = raw_data
        if data.bytesize < HEADER_SIZE
          raise CorruptedTableError,
                "Failed to parse CFF2 header: need #{HEADER_SIZE} bytes, got #{data.bytesize}"
        end

        header = Cff2Header.read(data.byteslice(0, HEADER_SIZE))
        unless header.major_version == 2 && header.minor_version.zero?
          raise CorruptedTableError,
                "Invalid CFF2 version: #{header.major_version}.#{header.minor_version}"
        end
        if header.header_size < HEADER_SIZE
          raise CorruptedTableError,
                "Invalid CFF2 header size: #{header.header_size}"
        end
        if header.header_size + header.top_dict_length > data.bytesize
          raise CorruptedTableError,
                "CFF2 Top DICT runs past the table"
        end

        header
      end

      # Parse the Top DICT.
      def parse_top_dict!
        data = raw_data.byteslice(@header.header_size, @header.top_dict_length)
        parse_dict(data)
      rescue CorruptedTableError => e
        raise CorruptedTableError, "Failed to parse CFF2 Top DICT: #{e.message}"
      end

      # Parse a CFF2 DICT: integers/reals with operators 0..27 (12 escapes).
      #
      # @param data [String] DICT bytes
      # @return [Hash] operator => operand(s)
      def parse_dict(data)
        dict = {}
        stack = []
        vsindex = 0
        pos = 0
        len = data.bytesize

        while pos < len
          lead = data.getbyte(pos)
          pos += 1

          if lead <= 27
            if lead == 12
              second = data.getbyte(pos)
              raise CorruptedTableError, "Unexpected end of DICT" if second.nil?

              pos += 1
              operator = [12, second]
            else
              operator = lead
            end

            case operator
            when VSINDEX_OPERATOR
              vsindex = stack.pop.to_i
            when BLEND_OPERATOR
              stack = apply_dict_blend(stack, vsindex)
            else
              dict[operator] = stack.size == 1 ? stack.first : stack.dup
              stack.clear
            end
          else
            value, pos = read_dict_number(data, pos - 1)
            stack << value
          end
        end
        dict
      end

      # Apply a CFF2 DICT blend to the operand stack: the last operand is
      # the number of blended values; the preceding operands are the values
      # followed by one delta per region for each value.
      def apply_dict_blend(stack, vsindex)
        unless @var_store
          raise CorruptedTableError, "Blend operator used without a variation store"
        end
        return stack if stack.empty?

        count = stack.pop.to_i
        return stack if count <= 0

        regions = @var_store.region_count(vsindex)
        needed = count * (regions + 1)
        if stack.size < needed
          raise CorruptedTableError,
                "Blend operator requires #{needed} operands, got #{stack.size}"
        end

        operands = stack.pop(needed)
        scalars = @var_store.scalars(vsindex)
        values = Array.new(count) do |i|
          regions.times.reduce(operands[i]) do |acc, r|
            acc + (operands[count + (i * regions) + r] * scalars[r])
          end
        end
        stack.concat(values)
      end

      # Read one DICT number at +pos+ (the lead byte position).
      def read_dict_number(data, pos)
        lead = data.getbyte(pos)
        pos += 1
        case lead
        when 28
          [read_bytes(data, pos, 2).unpack1("s>"), pos + 2]
        when 29
          [read_bytes(data, pos, 4).unpack1("l>"), pos + 4]
        when 30
          read_dict_real(data, pos)
        when 32..246
          [lead - 139, pos]
        when 247..250
          b = read_byte_at(data, pos)
          [(lead - 247) * 256 + b + 108, pos + 1]
        when 251..254
          b = read_byte_at(data, pos)
          [-(lead - 251) * 256 - b - 108, pos + 1]
        else
          raise CorruptedTableError, "Invalid DICT operand byte: #{lead}"
        end
      end

      def read_dict_real(data, pos)
        nibbles = []
        loop do
          byte = read_byte_at(data, pos)
          pos += 1
          high = byte >> 4
          low = byte & 0x0F
          break if high == 0x0F

          nibbles << high
          break if low == 0x0F

          nibbles << low
        end

        text = +""
        nibbles.each do |nibble|
          case nibble
          when 0..9 then text << nibble.to_s
          when 0x0A then text << "."
          when 0x0B then text << "e"
          when 0x0C then text << "e-"
          when 0x0E then text << "-"
          end
        end
        [text.to_f, pos]
      end

      def read_byte_at(data, pos)
        byte = data.getbyte(pos)
        raise CorruptedTableError, "Unexpected end of DICT" if byte.nil?

        byte
      end

      def read_bytes(data, pos, length)
        if pos.negative? || length.negative? || pos + length > data.bytesize
          raise CorruptedTableError, "Unexpected end of DICT"
        end

        data.byteslice(pos, length)
      end

      def parse_var_store!
        offset = @top_dict[VSTORE_OPERATOR]
        return nil unless offset

        VarStore.read(raw_data, offset)
      rescue CorruptedTableError => e
        raise CorruptedTableError, "Failed to parse CFF2 variation store: #{e.message}"
      end

      def parse_charstrings_index!
        offset = @top_dict[CHARSTRINGS_OPERATOR]
        return nil unless offset

        Cff2::Index.read(raw_data, offset)
      rescue CorruptedTableError => e
        raise CorruptedTableError, "Failed to parse CharStrings INDEX: #{e.message}"
      end

      def parse_font_dicts!
        offset = @top_dict[FDARRAY_OPERATOR]
        return [] unless offset

        index = Cff2::Index.read(raw_data, offset)
        index.to_a.map { |bytes| parse_dict(bytes) }
      rescue CorruptedTableError => e
        raise CorruptedTableError, "Failed to parse FDArray: #{e.message}"
      end

      def parse_fd_select!
        offset = @top_dict[FDSELECT_OPERATOR]
        return nil unless offset

        count = @charstrings_index ? @charstrings_index.count : 0
        FdSelect.read(raw_data, offset, count)
      rescue CorruptedTableError => e
        raise CorruptedTableError, "Failed to parse FDSelect: #{e.message}"
      end

      # Private DICT and Local Subr INDEX for each Font DICT, cached per
      # blend evaluation context.
      def font_sources(coords: nil, round_blends: false)
        @font_sources ||= {}
        key = [coords, round_blends]
        return @font_sources[key] if @font_sources.key?(key)

        @font_sources[key] = @font_dicts.map do |font_dict|
          info = font_dict[PRIVATE_OPERATOR]
          next [nil, nil] unless info.is_a?(Array) && info.length == 2

          size, offset = info
          next [nil, nil] if size <= 0 || offset.negative?

          bytes = raw_data.byteslice(offset, size)
          next [nil, nil] unless bytes

          priv = Cff::PrivateDict.new(bytes, cff2: true,
                                             var_store: @var_store,
                                             coords: coords,
                                             round_blends: round_blends)
          [priv, parse_local_subrs(priv, offset)]
        end
      end

      def parse_local_subrs(priv, private_offset)
        subrs_offset = priv.subrs
        return nil unless subrs_offset

        absolute = private_offset + subrs_offset
        io = StringIO.new(raw_data)
        io.seek(absolute)
        Cff2::Index.new(io, absolute)
      rescue CorruptedTableError => e
        raise CorruptedTableError, "Failed to parse Local Subr INDEX: #{e.message}"
      end

      def parse_private_dict(font_dict, coords: nil, round_blends: false)
        info = font_dict[PRIVATE_OPERATOR]
        return nil unless info.is_a?(Array) && info.length == 2

        size, offset = info
        return nil if size <= 0 || offset.negative?

        bytes = raw_data.byteslice(offset, size)
        return nil unless bytes

        Cff::PrivateDict.new(bytes, cff2: true, var_store: @var_store,
                                    coords: coords,
                                    round_blends: round_blends)
      rescue CorruptedTableError => e
        raise CorruptedTableError, "Failed to parse Private DICT: #{e.message}"
      end
    end
  end
end
