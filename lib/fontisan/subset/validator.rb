# frozen_string_literal: true

module Fontisan
  module Subset
    # Fail-closed output validation.
    #
    # After the subset font has been assembled, {Validator} re-parses the
    # SFNT directory and every table that carries glyph IDs or structural
    # pointers. Any out-of-bounds offset, glyph count mismatch, or glyph
    # reference beyond the subset's glyph count raises
    # {Fontisan::SubsettingError} instead of returning a silently corrupted
    # font.
    class Validator
      SFNT_TRUETYPE = 0x00010000
      SFNT_OTTO = 0x4F54544F
      STRATEGY_VALIDATORS = {
        "CFF " => :validate_cff,
        "GSUB" => :validate_gsub,
        "GPOS" => :validate_gpos,
        "GDEF" => :validate_gdef,
        "COLR" => :validate_colr,
        "CPAL" => :validate_cpal,
        "SVG " => :validate_svg,
        "sbix" => :validate_sbix,
        "kern" => :validate_kern,
        "BASE" => :validate_base,
        "JSTF" => :validate_jstf,
        "VORG" => :validate_vorg,
        "MATH" => :validate_math,
      }.freeze

      def initialize(bytes, mapping:, options:)
        @bytes = bytes.b
        @mapping = mapping
        @options = options
        @num_glyphs = mapping.size
        @errors = []
      end

      # Run all checks; raise SubsettingError on the first failure.
      #
      # @return [true]
      def validate!
        @tables = parse_directory
        validate_glyph_count
        validate_required_tables
        validate_maxp(@tables["maxp"])
        validate_head
        validate_hhea_hmtx
        validate_vhea_vmtx
        validate_loca_glyf
        validate_cmap
        validate_post
        validate_name
        validate_cff2(@tables["CFF2"]) if @tables["CFF2"]
        STRATEGY_VALIDATORS.each do |tag, method_name|
          data = @tables[tag]
          next unless data

          send(method_name, data)
        end
        raise Fontisan::SubsettingError, @errors.first unless @errors.empty?
      end

      private

      def fail!(message)
        @errors << "Subset validation failed: #{message}"
        raise Fontisan::SubsettingError, message
      end

      # ---------- SFNT directory ----------

      def parse_directory
        fail!("font is too short for an SFNT header") if @bytes.bytesize < 12
        version = u32(0)
        num_tables = u16(4)
        fail!("numTables is zero") if num_tables.zero?
        dir_end = 12 + (num_tables * 16)
        fail!("table directory runs past end of font") if dir_end > @bytes.bytesize

        tables = {}
        entries = []
        num_tables.times do |i|
          off = 12 + (i * 16)
          tag = @bytes.byteslice(off, 4).force_encoding(Encoding::UTF_8)
          table_off = u32(off + 8)
          table_len = u32(off + 12)
          fail!("duplicate table '#{tag}'") if tables.key?(tag)
          if table_off < dir_end || table_off + table_len > @bytes.bytesize
            fail!("table '#{tag}' [#{table_off}, #{table_off + table_len}) outside font")
          end
          if (table_off % 4) != 0
            fail!("table '#{tag}' offset #{table_off} is not 4-byte aligned")
          end

          entries << [table_off, table_len, tag]
          tables[tag] = @bytes.byteslice(table_off, table_len)
        end

        entries.select { |_o, len, _t| len.positive? }
          .sort_by { |o, _l, _t| o }
          .each_cons(2) do |(o1, l1, t1), (o2, _l2, t2)|
          if o1 + l1 > o2
            fail!("tables '#{t1}' and '#{t2}' overlap")
          end
        end

        has_cff = tables.key?("CFF ") || tables.key?("CFF2")
        if has_cff
          fail!("sfnt version is not OTTO for a CFF font") unless version == SFNT_OTTO
        elsif version != SFNT_TRUETYPE
          fail!("sfnt version 0x#{version.to_s(16)} does not match the table set")
        end
        tables
      end

      # ---------- core tables ----------

      def validate_glyph_count
        fail!("mapping has no glyphs") if @num_glyphs.zero?
        fail!("numGlyphs exceeds 65535") if @num_glyphs > 0xFFFF
      end

      def validate_required_tables
        %w[head maxp hhea hmtx cmap].each do |tag|
          fail!("required table '#{tag}' is missing") unless @tables[tag]
        end
      end

      def validate_head
        data = @tables["head"]
        fail!("head: table too short (#{data.bytesize} bytes)") if data.bytesize < 54
      end

      def validate_maxp(data)
        if data.bytesize < 6
          fail!("maxp: table too short (#{data.bytesize} bytes)")
        end
        version = u32_at(data, 0, "maxp")
        unless [0x00005000, 0x00010000].include?(version)
          fail!("maxp: unsupported version 0x#{version.to_s(16)}")
        end
        count = u16_at(data, 4, "maxp")
        unless count == @num_glyphs
          fail!("maxp: numGlyphs #{count} != subset glyph count #{@num_glyphs}")
        end
      end

      def validate_hhea_hmtx
        hhea = @tables["hhea"]
        hmtx = @tables["hmtx"]
        fail!("hhea: table too short (#{hhea.bytesize} bytes)") if hhea.bytesize < 36
        number = u16_at(hhea, 34, "hhea")
        if number.zero? || number > @num_glyphs
          fail!("hhea: numberOfHMetrics #{number} out of range for #{@num_glyphs} glyphs")
        end
        return if hmtx.nil?

        required = (number * 4) + ((@num_glyphs - number) * 2)
        if hmtx.bytesize < required
          fail!("hmtx: table is #{hmtx.bytesize} bytes, need #{required}")
        end
      end

      def validate_vhea_vmtx
        vhea = @tables["vhea"]
        vmtx = @tables["vmtx"]
        if vhea.nil? ^ vmtx.nil?
          fail!("vhea and vmtx must be present together")
        end
        return if vhea.nil?

        fail!("vhea: table too short (#{vhea.bytesize} bytes)") if vhea.bytesize < 36
        number = u16_at(vhea, 34, "vhea")
        if number.zero? || number > @num_glyphs
          fail!("vhea: numberOfVMetrics #{number} out of range for #{@num_glyphs} glyphs")
        end
        required = (number * 4) + ((@num_glyphs - number) * 2)
        if vmtx.bytesize < required
          fail!("vmtx: table is #{vmtx.bytesize} bytes, need #{required}")
        end
      end

      def validate_loca_glyf
        loca = @tables["loca"]
        glyf = @tables["glyf"]
        if loca.nil? ^ glyf.nil?
          fail!("loca and glyf must be present together")
        end
        return if loca.nil?

        head = @tables["head"]
        loc_format = s16_at(head, 50, "head")
        unless [0, 1].include?(loc_format)
          fail!("head: invalid indexToLocFormat #{loc_format}")
        end
        entry_size = loc_format.zero? ? 2 : 4
        expected = (@num_glyphs + 1) * entry_size
        if loca.bytesize != expected
          fail!("loca: size #{loca.bytesize} != expected #{expected} for #{@num_glyphs} glyphs")
        end

        offsets = Array.new(@num_glyphs + 1) do |i|
          if loc_format.zero?
            u16_at(loca, i * 2, "loca") * 2
          else
            u32_at(loca, i * 4, "loca")
          end
        end
        offsets.each_cons(2) do |prev, curr|
          fail!("loca: offsets are not ascending") if curr < prev
        end
        if offsets.last > glyf.bytesize
          fail!("loca: final offset #{offsets.last} exceeds glyf size #{glyf.bytesize}")
        end

        @num_glyphs.times do |gid|
          start_off = offsets[gid]
          end_off = offsets[gid + 1]
          next if end_off == start_off

          validate_glyph(glyf, start_off, end_off - start_off, gid)
        end
      end

      def validate_glyph(glyf, start_off, length, gid)
        fail!("glyf: glyph #{gid} is #{length} bytes (< 10)") if length < 10
        num_contours = s16_at(glyf, start_off, "glyf")
        if num_contours == -1
          validate_compound(glyf, start_off, length, gid)
        elsif num_contours >= 0
          need = 10 + (num_contours * 2) + 2
          fail!("glyf: glyph #{gid} simple header truncated") if length < need
          instruction_len = u16_at(glyf, start_off + 10 + (num_contours * 2), "glyf")
          if need + instruction_len > length
            fail!("glyf: glyph #{gid} instructions run past glyph data")
          end
        else
          fail!("glyf: glyph #{gid} has invalid contour count #{num_contours}")
        end
      end

      def validate_compound(glyf, start_off, length, gid)
        pos = start_off + 10
        finish = start_off + length
        components = 0
        loop do
          if pos + 4 > finish
            fail!("glyf: glyph #{gid} composite record truncated")
          end
          flags = u16_at(glyf, pos, "glyf")
          glyph_index = u16_at(glyf, pos + 2, "glyf")
          if glyph_index >= @num_glyphs
            fail!("glyf: glyph #{gid} component references glyph #{glyph_index} >= numGlyphs")
          end
          pos += 4
          pos += (flags & 0x0001).zero? ? 2 : 4
          if (flags & 0x0080) != 0
            pos += 8
          elsif (flags & 0x0040) != 0
            pos += 4
          elsif (flags & 0x0008) != 0
            pos += 2
          end
          fail!("glyf: glyph #{gid} composite record runs past glyph data") if pos > finish
          components += 1
          fail!("glyf: glyph #{gid} has too many components") if components > 1000
          break if (flags & 0x0020).zero?
        end
      end

      def validate_cmap
        data = @tables["cmap"]
        fail!("cmap: table too short") if data.bytesize < 4
        num_tables = u16_at(data, 2, "cmap")
        if 4 + (num_tables * 8) > data.bytesize
          fail!("cmap: encoding records run past table")
        end
        num_tables.times do |i|
          rec = 4 + (i * 8)
          offset = u32_at(data, rec + 4, "cmap")
          if offset + 2 > data.bytesize
            fail!("cmap: subtable offset #{offset} outside table")
          end
          fmt = u16_at(data, offset, "cmap")
          length = case fmt
                   when 0, 2, 4, 6
                     u16_at(data, offset + 2, "cmap")
                   when 8, 10, 12, 13
                     u32_at(data, offset + 4, "cmap")
                   when 14
                     u32_at(data, offset + 2, "cmap")
                   else
                     fail!("cmap: unsupported subtable format #{fmt}")
                   end
          if length < 4 || offset + length > data.bytesize
            fail!("cmap: subtable runs past table")
          end
        end

        cmap = begin
          Tables::Cmap.read(data)
        rescue StandardError => e
          fail!("cmap: failed to parse: #{e.message}")
        end
        mappings = cmap.unicode_mappings
        fail!("cmap: failed to read mappings") if mappings.nil?
        mappings.each do |codepoint, gid|
          if codepoint.negative? || codepoint > 0x10FFFF
            fail!("cmap: codepoint 0x#{codepoint.to_s(16)} out of range")
          end
          if gid >= @num_glyphs
            fail!("cmap: codepoint U+#{codepoint.to_s(16).upcase} maps to glyph #{gid} >= numGlyphs")
          end
        end
      end

      def validate_post
        data = @tables["post"]
        return if data.nil?

        fail!("post: table too short (#{data.bytesize} bytes)") if data.bytesize < 32
        version = u32_at(data, 0, "post")
        case version
        when 0x00030000
          nil
        when 0x00020000
          parsed = TableStrategy::Post.parse_v2_table(data, tag: "post")
          unless parsed[:indices].size == @num_glyphs
            fail!("post: glyph name count #{parsed[:indices].size} != #{@num_glyphs}")
          end
          parsed[:indices].each_with_index do |index, gid|
            next if index < 258

            if index - 258 >= parsed[:custom_names].size
              fail!("post: glyph #{gid} name index #{index} has no custom string")
            end
          end
        when 0x00010000
          fail!("post: version 1 with #{@num_glyphs} glyphs exceeds 258") if @num_glyphs > 258
        else
          fail!("post: unsupported version 0x#{version.to_s(16)}")
        end
      end

      def validate_name
        data = @tables["name"]
        return if data.nil?

        fail!("name: table too short (#{data.bytesize} bytes)") if data.bytesize < 6
        format = u16_at(data, 0, "name")
        unless [0, 1].include?(format)
          fail!("name: unsupported format #{format}")
        end
        count = u16_at(data, 2, "name")
        string_offset = u16_at(data, 4, "name")
        record_end = 6 + (count * 12)
        fail!("name: name records run past table") if record_end > data.bytesize
        fail!("name: string storage starts inside header") if string_offset < record_end && count.positive?
        if string_offset > data.bytesize
          fail!("name: string storage offset outside table")
        end
        return unless format == 1

        fail!("name: format 1 language tag count missing") if record_end + 2 > data.bytesize
        lang_count = u16_at(data, record_end, "name")
        if record_end + 2 + (lang_count * 4) > data.bytesize
          fail!("name: language tag records run past table")
        end
      end

      def validate_cff(data)
        TableStrategy::Cff.validate(data, num_glyphs: @num_glyphs)
      end

      def validate_cff2(data)
        cff2 = Tables::Cff2.read(data)
        unless cff2.glyph_count == @num_glyphs
          fail!("CFF2: CharStrings count #{cff2.glyph_count} != numGlyphs #{@num_glyphs}")
        end
        fds = cff2.font_dicts
        fail!("CFF2: FDArray is empty") if fds.empty?
        if (selection = cff2.fd_select)
          unless selection.length == @num_glyphs
            fail!("CFF2: FDSelect length #{selection.length} != numGlyphs #{@num_glyphs}")
          end
          selection.each do |fd|
            fail!("CFF2: FDSelect index #{fd} >= FDArray size #{fds.size}") if fd >= fds.size
          end
        end
        fds.each_with_index do |fd, index|
          priv = fd[18]
          next unless priv

          unless priv.is_a?(Array) && priv.size == 2
            fail!("CFF2: Font DICT #{index} has invalid Private operator")
          end
          size, offset = priv
          if size.negative? || offset.negative? || offset + size > data.bytesize
            fail!("CFF2: Font DICT #{index} Private DICT outside table")
          end
          validate_cff2_private(data, offset, size, index)
        end
      rescue Fontisan::SubsettingError
        raise
      rescue StandardError => e
        fail!("CFF2: failed to parse: #{e.message}")
      end

      def validate_cff2_private(data, offset, size, index)
        bytes = data.byteslice(offset, size)
        entries = TableStrategy::RawBytes.dict_entries(bytes, "CFF2", cff2: true)
        subrs = entries.reverse.find { |e| e.operator == 19 }
        return unless subrs

        unless subrs.operands.size == 1 && subrs.operands.first.is_a?(Integer)
          fail!("CFF2: Font DICT #{index} has invalid Subrs operand")
        end
        value = subrs.operands.first
        return if value.zero?

        fail!("CFF2: font DICT #{index} has negative Subrs offset") if value.negative?

        abs = offset + value
        local = Tables::Cff2::Index.read(data, abs)
        if abs + local.total_size > data.bytesize
          fail!("CFF2: Local Subr INDEX runs past table")
        end
      end

      # ---------- layout ----------

      def validate_gsub(data)
        LayoutValidator.validate_gsub(data, @num_glyphs)
      end

      def validate_gpos(data)
        LayoutValidator.validate_gpos(data, @num_glyphs)
      end

      def validate_gdef(data)
        LayoutValidator.validate_gdef(data, @num_glyphs)
      end

      # ---------- new strategy validators ----------

      def validate_colr(data)
        TableStrategy::Colr.validate(data, num_glyphs: @num_glyphs)
      end

      def validate_cpal(data)
        TableStrategy::Cpal.validate(data, num_glyphs: @num_glyphs)
      end

      def validate_svg(data)
        TableStrategy::Svg.validate(data, num_glyphs: @num_glyphs)
      end

      def validate_sbix(data)
        TableStrategy::Sbix.validate(data, num_glyphs: @num_glyphs)
      end

      def validate_kern(data)
        TableStrategy::Kern.validate(data, num_glyphs: @num_glyphs)
      end

      def validate_base(data)
        TableStrategy::Base.validate(data, num_glyphs: @num_glyphs)
      end

      def validate_jstf(data)
        TableStrategy::Jstf.validate(
          data, num_glyphs: @num_glyphs,
                lookup_validator: lambda do |slice|
                  LayoutValidator.validate_gpos_lookup(slice, @num_glyphs)
                end
        )
      end

      def validate_vorg(data)
        TableStrategy::Vorg.validate(data, num_glyphs: @num_glyphs)
      end

      def validate_math(data)
        TableStrategy::MathTable.validate(data, num_glyphs: @num_glyphs)
      end

      # ---------- byte helpers ----------

      def u16(off)
        if off.negative? || off + 2 > @bytes.bytesize
          fail!("truncated uint16 at offset #{off}")
        end
        @bytes.byteslice(off, 2).unpack1("n")
      end

      def u32(off)
        if off.negative? || off + 4 > @bytes.bytesize
          fail!("truncated uint32 at offset #{off}")
        end
        @bytes.byteslice(off, 4).unpack1("N")
      end

      def u16_at(data, off, tag)
        if off.negative? || off + 2 > data.bytesize
          fail!("#{tag}: truncated uint16 at offset #{off}")
        end
        data.byteslice(off, 2).unpack1("n")
      end

      def u32_at(data, off, tag)
        if off.negative? || off + 4 > data.bytesize
          fail!("#{tag}: truncated uint32 at offset #{off}")
        end
        data.byteslice(off, 4).unpack1("N")
      end

      def s16_at(data, off, tag)
        value = u16_at(data, off, tag)
        value >= 0x8000 ? value - 0x10000 : value
      end
    end
  end
end
