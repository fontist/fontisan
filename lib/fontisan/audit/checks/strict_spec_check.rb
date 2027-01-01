# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Strict OpenType specification compliance checks, independent of the
      # Ruby reference implementation's quirks.
      #
      # The default profiles mirror the reference: a malformed table may be
      # accepted (or fail with a Ruby-specific exception) the same way it is
      # there. This check enforces the specification directly:
      #
      #   - sfnt table directory: sorted tags, overlap, file bounds, required
      #     tables per flavour, non-zero padding
      #   - checksums: per-table directory checksums and
      #     head.checkSumAdjustment against the whole-font checksum
      #   - glyph-indexed tables: loca monotonicity/bounds, composite glyph
      #     component GIDs, cmap glyph IDs, hmtx/metrics consistency,
      #     GSUB/GPOS/GDEF offsets and COLR structure/references (glyph IDs,
      #     palette indices, varIndexBase sequences, clip ranges)
      #
      # Malformed tables never raise out of the check: each rule catches parse
      # failures and reports a structured issue instead.
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/
      class StrictSpecCheck < Check
        MAX_ISSUES_PER_RULE = 8
        CHECKSUM_ADJUSTMENT_MAGIC = 0xB1B0AFBA
        SFNT_TRUETYPE_VERSION = 0x00010000
        SFNT_TRUE_VERSION = 0x74727565
        SFNT_OTTO_VERSION = 0x4F54544F
        REQUIRED_BASE_TABLES = %w[cmap head hhea hmtx maxp name OS/2 post].freeze
        LAYOUT_TAGS = %w[GSUB GPOS GDEF].freeze

        COMPOSITE_ARG_1_AND_2_ARE_WORDS = 0x0001
        COMPOSITE_WE_HAVE_A_SCALE = 0x0008
        COMPOSITE_MORE_COMPONENTS = 0x0020
        COMPOSITE_WE_HAVE_AN_X_AND_Y_SCALE = 0x0040
        COMPOSITE_WE_HAVE_A_TWO_BY_TWO = 0x0080
        LOOKUP_FLAG_USE_MARK_FILTERING_SET = 0x0010
        CMAP_GID_ITERATION_BUDGET = 200_000
        CMAP_TOTAL_ITERATION_BUDGET = 2_000_000
        LAYOUT_WORK_LIMIT = 4_000_000
        MAX_COMPOSITE_COMPONENTS = 10_000
        MAX_COMPOSITE_WORK = 1_000_000
        MAX_RECONSTRUCT_BYTES = 64 * 1024 * 1024

        # Internal signal for a structurally unreadable table.
        class ParseFailure < StandardError; end

        # Bounds-checked big-endian reader over one table's bytes.
        class BinaryView
          def initialize(bytes)
            @bytes = bytes.to_s.b
          end

          attr_reader :bytes

          def bytesize
            @bytes.bytesize
          end

          def in_bounds?(offset, length = 1)
            offset >= 0 && length >= 0 && offset + length <= bytesize
          end

          def require_bounds(offset, length = 1)
            return if in_bounds?(offset, length)

            raise ParseFailure,
                  "read of #{length} byte(s) at offset #{offset} exceeds " \
                  "table size #{bytesize}"
          end

          def u8(offset)
            require_bounds(offset, 1)
            @bytes.getbyte(offset)
          end

          def u16(offset)
            require_bounds(offset, 2)
            @bytes.byteslice(offset, 2).unpack1("n")
          end

          def s16(offset)
            require_bounds(offset, 2)
            @bytes.byteslice(offset, 2).unpack1("s>")
          end

          def u32(offset)
            require_bounds(offset, 4)
            @bytes.byteslice(offset, 4).unpack1("N")
          end

          def slice(offset, length)
            require_bounds(offset, length)
            @bytes.byteslice(offset, length)
          end
        end

        def self.call(font)
          new(font).call
        end

        def self.code
          :strict_spec
        end

        def initialize(font)
          super()
          @font = font
          @issues = []
          @table_bytes = {}
        end

        # @return [Array<Models::ValidationReport::Issue>]
        def call
          safe("head.parse") { validate_typed_table_parse("head") }
          safe("hhea.parse") { validate_typed_table_parse("hhea") }
          safe("maxp.parse") { validate_typed_table_parse("maxp") }
          safe("directory.table_order") { validate_table_order }
          safe("directory.overlap") { validate_table_overlap }
          safe("directory.out_of_bounds") { validate_table_bounds }
          safe("directory.missing_table") { validate_missing_tables }
          safe("directory.nonzero_padding") { validate_directory_padding }
          safe("checksum.table") { validate_table_checksums }
          safe("checksum.head_adjustment") { validate_head_adjustment }
          safe("loca.non_monotonic") { validate_loca_monotonic }
          safe("loca.out_of_bounds") { validate_loca_bounds }
          safe("glyf.composite_gid") { validate_glyf_composites }
          safe("cmap.glyph_id") { validate_cmap }
          safe("hmtx.metric_count") { validate_hmtx_metrics }
          safe("layout.offset") { validate_layout }
          safe("colr.paint") { validate_colr }
          @issues
        end

        private

        # ---------- issue bookkeeping ----------

        def safe(location)
          yield
        rescue StandardError => e
          emit(location,
               "Strict spec check failed while validating #{location}: " \
               "#{e.class}: #{e.message}")
        end

        def emit(location, message, severity: :error)
          return if issue_count(location) >= MAX_ISSUES_PER_RULE

          @issues << self.class.issue(severity: severity,
                                      message: message,
                                      location: location)
        end

        def issue_count(location)
          @issues.count { |issue| issue.location == location }
        end

        def capped?(location)
          issue_count(location) >= MAX_ISSUES_PER_RULE
        end

        # ---------- shared font access ----------

        def sfnt_font?
          @font.is_a?(SfntFont)
        end

        def wrapper_font?
          @font.is_a?(WoffFont) || @font.is_a?(Woff2Font)
        end

        def entries
          @entries ||= sfnt_font? ? @font.tables.to_a : []
        end

        def raw_tag(tag)
          binary = tag.to_s.dup.force_encoding(Encoding::BINARY)
          binary.byteslice(0, 4).to_s.ljust(4, "\x00")
        end

        def printable_tag(tag)
          raw_tag(tag).force_encoding(Encoding::UTF_8).scrub
        end

        def table_bytes(tag)
          return @table_bytes[tag] if @table_bytes.key?(tag)

          data = begin
            @font.table_data(tag)
          rescue StandardError
            nil
          end
          @table_bytes[tag] = data.is_a?(String) ? data : nil
        end

        def source_offset
          sfnt_font? ? @font.source_offset.to_i : 0
        end

        def raw_bytes
          return @raw_bytes if defined?(@raw_bytes)

          @raw_bytes = load_raw_bytes
        end

        def load_raw_bytes
          return nil unless sfnt_font?

          path = @font.source_path
          if path && File.file?(path)
            begin
              return File.binread(path)
            rescue SystemCallError
              nil
            end
          end
          reconstruct_sfnt_bytes
        end

        # Rebuild the canonical SFNT byte layout from the loaded directory and
        # table data when the original file bytes are not available. A directory
        # with implausible offsets is refused instead of allocating a huge
        # buffer; the bounds rule then reports it from the truncated data.
        def reconstruct_sfnt_bytes
          base = source_offset
          dir_size = 12 + (entries.size * 16)
          size = base + dir_size
          entries.each do |entry|
            size = [size, entry.offset.to_i + entry.table_length.to_i].max
          end
          return nil if size > MAX_RECONSTRUCT_BYTES

          out = "\x00".b * size
          header = @font.header
          out[base, 12] = [
            header.sfnt_version.to_i, header.num_tables.to_i,
            header.search_range.to_i, header.entry_selector.to_i,
            header.range_shift.to_i
          ].pack("Nnnnn")
          entries.each_with_index do |entry, index|
            write_reconstructed_entry(out, base, entry, index)
          end
          out
        end

        def write_reconstructed_entry(out, base, entry, index)
          tag = raw_tag(entry.tag)
          out[base + 12 + (index * 16), 16] =
            [tag, entry.checksum.to_i, entry.offset.to_i,
             entry.table_length.to_i].pack("a4NNN")
          data = table_bytes(tag.dup.force_encoding(Encoding::UTF_8))
          return unless data

          offset = entry.offset.to_i
          length = [data.bytesize, entry.table_length.to_i].min
          return unless offset >= 0 && offset + length <= out.bytesize

          out[offset, length] = data.byteslice(0, length).b
        end

        def validate_typed_table_parse(tag)
          return unless @font.has_table?(tag)
          if sfnt_font? && (@font.loading_mode != :full || @font.lazy_load_enabled)
            return
          end

          begin
            @font.table(tag)
          rescue StandardError => e
            emit("#{tag}.parse",
                 "#{tag} table could not be parsed: #{e.class}: #{e.message}")
          end
        end

        def sfnt_flavor
          if sfnt_font?
            @font.header.sfnt_version.to_i
          elsif wrapper_font?
            @font.header.flavor.to_i
          end
        end

        # ---------- table directory ----------

        def validate_table_order
          tags = directory_tags
          tags.each_cons(2).with_index do |(prev, curr), index|
            next if prev < curr

            emit("directory.table_order",
                 "Table directory tags are not sorted in ascending order: " \
                 "'#{prev.to_s.force_encoding(Encoding::UTF_8).scrub}' at " \
                 "index #{index} is followed by " \
                 "'#{curr.to_s.force_encoding(Encoding::UTF_8).scrub}'")
            break if capped?("directory.table_order")
          end
        end

        def directory_tags
          return [] unless sfnt_font?

          entries.map { |entry| raw_tag(entry.tag) }
        end

        def validate_table_overlap
          return unless sfnt_font?

          dir_end = source_offset + 12 + (entries.size * 16)
          spans = entries.filter_map do |entry|
            length = entry.table_length.to_i
            next if length <= 0

            { tag: printable_tag(entry.tag), offset: entry.offset.to_i,
              length: length }
          end
          spans.each do |span|
            next if span[:offset] >= dir_end

            emit("directory.overlap",
                 "Table '#{span[:tag]}' at offset #{span[:offset]} overlaps " \
                 "the table directory (ends at #{dir_end})")
          end
          validate_span_overlaps(spans)
        end

        def validate_span_overlaps(spans)
          max_end = nil
          max_tag = nil
          spans.sort_by { |span| [span[:offset], span[:length]] }.each do |span|
            if max_end && span[:offset] < max_end
              emit("directory.overlap",
                   "Table '#{span[:tag]}' at offset #{span[:offset]} length " \
                   "#{span[:length]} overlaps table '#{max_tag}' (ends at " \
                   "#{max_end})")
            end
            span_end = span[:offset] + span[:length]
            next unless max_end.nil? || span_end > max_end

            max_end = span_end
            max_tag = span[:tag]
          end
        end

        def validate_table_bounds
          return unless sfnt_font?

          raw = raw_bytes
          if raw
            validate_table_bounds_against(raw.bytesize)
          else
            validate_table_lengths_without_raw
          end
        end

        def validate_table_bounds_against(file_size)
          dir_end = source_offset + 12 + (entries.size * 16)
          if dir_end > file_size
            emit("directory.out_of_bounds",
                 "Table directory ends at #{dir_end} but the file is " \
                 "#{file_size} bytes")
          end
          entries.each do |entry|
            offset = entry.offset.to_i
            length = entry.table_length.to_i
            next if offset <= file_size && offset + length <= file_size

            emit("directory.out_of_bounds",
                 "Table '#{printable_tag(entry.tag)}' (offset #{offset}, " \
                 "length #{length}) extends past the end of the file " \
                 "(#{file_size} bytes)")
          end
        end

        def validate_table_lengths_without_raw
          return unless @font.loading_mode == :full && !@font.lazy_load_enabled

          entries.each do |entry|
            length = entry.table_length.to_i
            next if length.zero?

            data = table_bytes(printable_tag(entry.tag))
            next if data && data.bytesize >= length

            emit("directory.out_of_bounds",
                 "Table '#{printable_tag(entry.tag)}' declares #{length} " \
                 "bytes but only #{data&.bytesize.to_i} are present")
          end
        end

        def validate_missing_tables
          flavor = sfnt_flavor
          return unless flavor

          required_tables_for(flavor).each do |tag|
            next if @font.has_table?(tag)

            emit("directory.missing_table",
                 "Required table '#{tag}' is missing for sfnt flavor " \
                 "0x#{flavor.to_s(16).upcase}")
          end
        end

        def required_tables_for(flavor)
          required = REQUIRED_BASE_TABLES.dup
          case flavor
          when SFNT_TRUETYPE_VERSION, SFNT_TRUE_VERSION
            required.push("glyf", "loca")
          when SFNT_OTTO_VERSION
            required << cff_outline_table
          end
          required << "STAT" if @font.has_table?("fvar")
          required
        end

        def cff_outline_table
          if @font.has_table?("CFF2") ||
              (@font.has_table?("fvar") && !@font.has_table?("CFF "))
            "CFF2"
          else
            "CFF "
          end
        end

        def validate_directory_padding
          return unless sfnt_font?

          raw = raw_bytes
          return unless raw

          spans = entries.filter_map do |entry|
            length = entry.table_length.to_i
            next if length <= 0

            { tag: printable_tag(entry.tag), offset: entry.offset.to_i,
              length: length }
          end
          offsets = spans.map { |span| span[:offset] }.uniq.sort
          spans.each do |span|
            next if capped?("directory.nonzero_padding")

            start = span[:offset] + span[:length]
            padded_end = span[:offset] + ((span[:length] + 3) & ~3)
            next_offset = offsets.bsearch { |off| off > span[:offset] } ||
              raw.bytesize
            stop = [padded_end, next_offset, raw.bytesize].min
            next if start >= raw.bytesize || stop <= start

            padding = raw.byteslice(start, stop - start)
            next unless padding
            next unless padding.each_byte.any? { |byte| !byte.zero? }

            emit("directory.nonzero_padding",
                 "Non-zero padding bytes after table '#{span[:tag]}' at " \
                 "offset #{start} (#{stop - start} byte(s))",
                 severity: :warning)
          end
        end

        # ---------- checksums ----------

        def validate_table_checksums
          if sfnt_font?
            validate_sfnt_table_checksums(entries)
          elsif @font.is_a?(WoffFont)
            validate_woff_table_checksums
          end
        end

        def validate_sfnt_table_checksums(list)
          raw = raw_bytes
          list.each do |entry|
            break if capped?("checksum.table")

            if raw && entry_out_of_bounds?(entry, raw.bytesize)
              next
            end

            tag = printable_tag(entry.tag)
            data = table_bytes(tag)
            next unless data

            compare_table_checksum(tag, data, entry.checksum.to_i)
          end
        end

        def entry_out_of_bounds?(entry, file_size)
          offset = entry.offset.to_i
          offset > file_size || offset + entry.table_length.to_i > file_size
        end

        def validate_woff_table_checksums
          @font.table_entries.each do |entry|
            break if capped?("checksum.table")

            tag = printable_tag(entry.tag)
            data = table_bytes(tag)
            next unless data

            compare_table_checksum(tag, data, entry.orig_checksum.to_i)
          end
        end

        def compare_table_checksum(tag, data, directory_checksum)
          computed = table_checksum(directory_checksum_source(tag, data))
          return if computed == directory_checksum

          emit("checksum.table",
               "Table '#{tag}' checksum mismatch: directory=0x" \
               "#{directory_checksum.to_s(16).upcase} computed=0x" \
               "#{computed.to_s(16).upcase}")
        end

        def directory_checksum_source(tag, data)
          return data unless tag == "head" && data && data.bytesize >= 12

          zeroed = data.dup.force_encoding(Encoding::BINARY)
          zeroed[8, 4] = "\x00\x00\x00\x00".b
          zeroed
        end

        def table_checksum(data)
          return 0 unless data

          bytes = data.dup.force_encoding(Encoding::BINARY)
          remainder = bytes.bytesize % 4
          bytes << ("\x00".b * (4 - remainder)) if remainder.positive?
          bytes.unpack("N*").sum & 0xFFFFFFFF
        end

        def validate_head_adjustment
          return unless sfnt_font?
          return if source_offset.positive?

          head_entry = entries.find { |entry| raw_tag(entry.tag) == "head" }
          return unless head_entry

          raw = raw_bytes
          return unless raw

          head_offset = head_entry.offset.to_i
          return unless head_offset >= 0 && head_offset + 12 <= raw.bytesize

          actual = head_adjustment_value(head_offset, raw)
          zeroed = raw.dup
          zeroed[head_offset + 8, 4] = "\x00\x00\x00\x00".b
          observed = table_checksum(zeroed)
          expected = (CHECKSUM_ADJUSTMENT_MAGIC - observed) & 0xFFFFFFFF
          return if actual == expected

          emit("checksum.head_adjustment",
               "head.checkSumAdjustment is 0x#{actual.to_s(16).upcase} " \
               "but the whole-font checksum (adjustment zeroed) is 0x" \
               "#{observed.to_s(16).upcase}, requiring 0x" \
               "#{expected.to_s(16).upcase}")
        end

        def head_adjustment_value(head_offset, raw)
          data = table_bytes("head")
          return data.byteslice(8, 4).unpack1("N") if data && data.bytesize >= 12

          raw.byteslice(head_offset + 8, 4).unpack1("N")
        end

        # ---------- glyph-indexed tables ----------

        def maxp_num_glyphs
          return @maxp_num_glyphs if defined?(@maxp_num_glyphs)

          @maxp_num_glyphs = begin
            data = table_bytes("maxp")
            if data && data.bytesize >= 6
              data.byteslice(4, 2).unpack1("n")
            elsif @font.has_table?("maxp")
              @font.table("maxp")&.num_glyphs.to_i
            end
          rescue StandardError
            nil
          end
        end

        def head_index_to_loc_format
          data = table_bytes("head")
          return nil unless data && data.bytesize >= 52

          data.byteslice(50, 2).unpack1("n")
        end

        def loca_context
          return @loca_context if defined?(@loca_context)

          @loca_context = build_loca_context
        end

        def build_loca_context
          num_glyphs = maxp_num_glyphs
          format = head_index_to_loc_format
          loca = table_bytes("loca")
          return nil unless num_glyphs && format && [0, 1].include?(format) && loca

          entry_size = format.zero? ? 2 : 4
          available = loca.bytesize / entry_size
          expected = num_glyphs + 1
          count = [available, expected].min
          offsets = Array.new(count) do |index|
            raw = loca.byteslice(index * entry_size, entry_size)
            value = raw.unpack1(format.zero? ? "n" : "N")
            format.zero? ? value * 2 : value
          end
          {
            offsets: offsets,
            available: available,
            expected: expected,
            glyf: table_bytes("glyf"),
          }
        end

        def validate_loca_monotonic
          context = loca_context
          return unless context

          context[:offsets].each_cons(2).with_index do |(prev, curr), index|
            next if curr >= prev

            emit("loca.non_monotonic",
                 "loca offset for glyph index #{index + 1} (#{curr}) is less " \
                 "than glyph index #{index} (#{prev})")
            break if capped?("loca.non_monotonic")
          end
        end

        def validate_loca_bounds
          context = loca_context
          return unless context

          validate_loca_count(context)
          glyf = context[:glyf]
          return unless glyf

          glyf_size = glyf.bytesize
          context[:offsets].each_with_index do |offset, index|
            next if offset <= glyf_size

            emit("loca.out_of_bounds",
                 "loca offset for glyph index #{index} (#{offset}) exceeds " \
                 "glyf table size (#{glyf_size} bytes)")
            break if capped?("loca.out_of_bounds")
          end
        end

        def validate_loca_count(context)
          return if context[:available] >= context[:expected]

          emit("loca.out_of_bounds",
               "loca table has #{context[:available]} offset(s) but " \
               "maxp.numGlyphs=#{maxp_num_glyphs} requires " \
               "#{context[:expected]}")
        end

        def validate_glyf_composites
          num_glyphs = maxp_num_glyphs
          context = loca_context
          return unless num_glyphs&.positive? && context && context[:glyf]

          glyf = context[:glyf]
          offsets = context[:offsets]
          @composite_work = MAX_COMPOSITE_WORK
          (offsets.size - 1).times do |glyph_id|
            break if capped?("glyf.composite_gid")
            break if @composite_work.negative?

            validate_one_composite_glyph(glyf, offsets, glyph_id, num_glyphs)
          end
        end

        def validate_one_composite_glyph(glyf, offsets, glyph_id, num_glyphs)
          start = offsets[glyph_id]
          stop = offsets[glyph_id + 1]
          return unless stop > start && stop <= glyf.bytesize

          glyph = glyf.byteslice(start, stop - start)
          return unless glyph && glyph.bytesize >= 2

          contours = glyph.byteslice(0, 2).unpack1("s>")
          return unless contours.negative?

          validate_composite_components(glyph, glyph_id, num_glyphs)
        end

        def validate_composite_components(glyph, glyph_id, num_glyphs)
          pos = 10
          count = 0
          while pos + 4 <= glyph.bytesize
            @composite_work -= 1
            if @composite_work.negative?
              emit("glyf.composite_gid",
                   "Composite glyph validation exceeded the work limit")
              return
            end
            count += 1
            if count > MAX_COMPOSITE_COMPONENTS
              emit("glyf.composite_gid",
                   "Composite glyph #{glyph_id} has too many components")
              return
            end
            flags = glyph.byteslice(pos, 2).unpack1("n")
            component_gid = glyph.byteslice(pos + 2, 2).unpack1("n")
            if component_gid >= num_glyphs
              emit("glyf.composite_gid",
                   "Composite glyph #{glyph_id} references component GID " \
                   "#{component_gid} (>= numGlyphs #{num_glyphs})")
              return if capped?("glyf.composite_gid")
            end
            next_pos = composite_next_position(glyph, glyph_id, pos, flags)
            return unless next_pos

            pos = next_pos
            break unless (flags & COMPOSITE_MORE_COMPONENTS) != 0
          end
        end

        def composite_next_position(glyph, glyph_id, pos, flags)
          cursor = pos + 4
          cursor += (flags & COMPOSITE_ARG_1_AND_2_ARE_WORDS).zero? ? 2 : 4
          cursor += component_transform_size(flags)
          if cursor > glyph.bytesize
            emit("glyf.composite_gid",
                 "Composite glyph #{glyph_id} has a truncated component record")
            return nil
          end
          cursor
        end

        def component_transform_size(flags)
          if (flags & COMPOSITE_WE_HAVE_A_SCALE) != 0
            2
          elsif (flags & COMPOSITE_WE_HAVE_AN_X_AND_Y_SCALE) != 0
            4
          elsif (flags & COMPOSITE_WE_HAVE_A_TWO_BY_TWO) != 0
            8
          else
            0
          end
        end

        # ---------- cmap ----------

        def validate_cmap
          num_glyphs = maxp_num_glyphs
          raw = table_bytes("cmap")
          return unless num_glyphs&.positive? && raw

          @cmap_budget = CMAP_TOTAL_ITERATION_BUDGET
          begin
            validate_cmap_view(BinaryView.new(raw), num_glyphs)
          rescue ParseFailure => e
            emit("cmap.glyph_id", "cmap: malformed table: #{e.message}")
          end
        end

        def consume_cmap_budget!
          @cmap_budget -= 1
          return unless @cmap_budget.negative?

          raise ParseFailure, "cmap mapping budget exceeded"
        end

        def validate_cmap_view(view, num_glyphs)
          if view.bytesize < 4
            emit("cmap.glyph_id",
                 "cmap table is #{view.bytesize} byte(s), shorter than its header")
            return
          end

          record_count = view.u16(2)
          if 4 + (record_count * 8) > view.bytesize
            emit("cmap.glyph_id",
                 "cmap encoding record array (#{record_count} records) " \
                 "extends past table end (#{view.bytesize} bytes)")
            record_count = (view.bytesize - 4) / 8
          end
          seen_offsets = {}
          record_count.times do |index|
            break if capped?("cmap.glyph_id")

            offset = view.u32(4 + (index * 8) + 4)
            next if seen_offsets[offset]

            seen_offsets[offset] = true
            validate_cmap_subtable(view, offset, num_glyphs)
          end
        end

        def validate_cmap_subtable(view, offset, num_glyphs)
          unless view.in_bounds?(offset, 2)
            emit("cmap.glyph_id",
                 "cmap subtable offset #{offset} is outside the table " \
                 "(#{view.bytesize} bytes)")
            return
          end

          format = view.u16(offset)
          case format
          when 0 then validate_cmap_format0(view, offset, num_glyphs)
          when 4 then validate_cmap_format4(view, offset, num_glyphs)
          when 6 then validate_cmap_format6(view, offset, num_glyphs)
          when 8 then validate_cmap_format8(view, offset, num_glyphs)
          when 10 then validate_cmap_format10(view, offset, num_glyphs)
          when 12, 13 then validate_cmap_format12(view, offset, num_glyphs, format)
          end
        end

        def validate_cmap_format0(view, offset, num_glyphs)
          view.require_bounds(offset, 6 + 256)
          256.times do |index|
            consume_cmap_budget!
            glyph = view.u8(offset + 6 + index)
            next if glyph < num_glyphs

            emit_cmap_gid("format 0", index, glyph, num_glyphs)
            break if capped?("cmap.glyph_id")
          end
        end

        def validate_cmap_format6(view, offset, num_glyphs)
          view.require_bounds(offset, 10)
          first_code = view.u16(offset + 6)
          entry_count = view.u16(offset + 8)
          view.require_bounds(offset + 10, entry_count * 2)
          entry_count.times do |index|
            consume_cmap_budget!
            glyph = view.u16(offset + 10 + (index * 2))
            next if glyph < num_glyphs

            emit_cmap_gid("format 6", first_code + index, glyph, num_glyphs)
            break if capped?("cmap.glyph_id")
          end
        end

        def validate_cmap_format10(view, offset, num_glyphs)
          view.require_bounds(offset, 20)
          start_code = view.u32(offset + 12)
          num_chars = view.u32(offset + 16)
          raise ParseFailure, "format 10 numChars #{num_chars} is too large" if num_chars > 0x100000

          view.require_bounds(offset + 20, num_chars * 2)
          budget = CMAP_GID_ITERATION_BUDGET
          num_chars.times do |index|
            break if capped?("cmap.glyph_id")

            budget -= 1
            raise ParseFailure, "format 10 mapping budget exceeded" if budget.negative?

            consume_cmap_budget!
            glyph = view.u16(offset + 20 + (index * 2))
            next if glyph < num_glyphs

            emit_cmap_gid("format 10", start_code + index, glyph, num_glyphs)
          end
        end

        def validate_cmap_format4(view, offset, num_glyphs)
          view.require_bounds(offset, 14)
          length = view.u16(offset + 2)
          seg_count = view.u16(offset + 6) / 2
          return if seg_count.zero?

          arrays = cmap_format4_arrays(offset, seg_count, length)
          view.require_bounds(offset, 14)
          view.require_bounds(offset + 14, (seg_count * 8) + 2)
          budget = [CMAP_GID_ITERATION_BUDGET]
          seg_count.times do |index|
            break if capped?("cmap.glyph_id")

            validate_cmap_format4_segment(view, arrays, index, num_glyphs,
                                          budget)
          end
        end

        def cmap_format4_arrays(offset, seg_count, length)
          subtable_end = offset + length
          end_codes = offset + 14
          start_codes = end_codes + (seg_count * 2) + 2
          deltas = start_codes + (seg_count * 2)
          ranges = deltas + (seg_count * 2)
          {
            end_codes: end_codes,
            start_codes: start_codes,
            deltas: deltas,
            ranges: ranges,
            limit: subtable_end,
          }
        end

        def validate_cmap_format4_segment(view, arrays, index, num_glyphs,
                                          budget)
          start_code = view.u16(arrays[:start_codes] + (index * 2))
          end_code = view.u16(arrays[:end_codes] + (index * 2))
          return if start_code > end_code

          delta = view.s16(arrays[:deltas] + (index * 2))
          range_offset = view.u16(arrays[:ranges] + (index * 2))
          if range_offset.zero?
            validate_cmap_format4_delta_segment(start_code, end_code, delta,
                                                num_glyphs)
          else
            validate_cmap_format4_range_segment(view, arrays, index, start_code,
                                                end_code, delta, range_offset,
                                                num_glyphs, budget)
          end
        end

        def validate_cmap_format4_delta_segment(start_code, end_code, delta,
                                                num_glyphs)
          max_gid = format4_delta_max_gid(start_code, end_code, delta)
          return if max_gid < num_glyphs

          emit("cmap.glyph_id",
               "cmap format 4 segment U+%04X..U+%04X maps glyph IDs up to " \
               "%d (>= numGlyphs %d)" %
               [start_code, end_code, max_gid, num_glyphs])
        end

        def format4_delta_max_gid(start_code, end_code, delta)
          span = end_code - start_code
          return 0xFFFF if span >= 0xFFFF

          first_gid = (start_code + delta) & 0xFFFF
          last_gid = (end_code + delta) & 0xFFFF
          if ((last_gid - first_gid) & 0xFFFF) == span
            last_gid
          else
            0xFFFF
          end
        end

        def validate_cmap_format4_range_segment(view, arrays, index, start_code,
                                                end_code, delta, range_offset,
                                                num_glyphs, budget)
          range_base = arrays[:ranges] + (index * 2) + range_offset
          (start_code..end_code).each do |code|
            break if capped?("cmap.glyph_id")

            budget[0] -= 1
            raise ParseFailure, "format 4 mapping budget exceeded" if budget[0].negative?

            consume_cmap_budget!
            address = range_base + ((code - start_code) * 2)
            word = view.u16(address)
            next if word.zero?

            glyph = (word + delta) & 0xFFFF
            next if glyph < num_glyphs

            emit_cmap_gid("format 4", code, glyph, num_glyphs)
          end
        end

        def validate_cmap_format8(view, offset, num_glyphs)
          view.require_bounds(offset, 12 + 8192 + 4)
          num_groups = view.u32(offset + 12 + 8192)
          validate_cmap_groups(view, offset + 12 + 8192 + 4, num_groups,
                               num_glyphs, "format 8")
        end

        def validate_cmap_format12(view, offset, num_glyphs, format)
          view.require_bounds(offset, 16)
          num_groups = view.u32(offset + 12)
          validate_cmap_groups(view, offset + 16, num_groups, num_glyphs,
                               "format #{format}", format: format)
        end

        def validate_cmap_groups(view, groups_start, num_groups, num_glyphs,
                                 label, format: 12)
          if groups_start > view.bytesize
            raise ParseFailure,
                  "#{label} group array starts past table end " \
                  "(#{view.bytesize} bytes)"
          end
          available = (view.bytesize - groups_start) / 12
          if num_groups > available
            emit("cmap.glyph_id",
                 "cmap #{label} declares #{num_groups} groups but only " \
                 "#{available} fit in the table")
            num_groups = available
          end
          num_groups.times do |index|
            break if capped?("cmap.glyph_id")

            consume_cmap_budget!
            validate_cmap_group(view, groups_start + (index * 12), num_glyphs,
                                label, format)
          end
        end

        def validate_cmap_group(view, position, num_glyphs, label, format)
          first_code = view.u32(position)
          last_code = view.u32(position + 4)
          start_gid = view.u32(position + 8)
          return if first_code > last_code

          max_gid = if format == 13
                      start_gid
                    else
                      start_gid + (last_code - first_code)
                    end
          return if max_gid < num_glyphs

          emit("cmap.glyph_id",
               "cmap #{label} group U+%04X..U+%04X maps GID %d (>= " \
               "numGlyphs %d)" %
               [first_code, last_code, max_gid, num_glyphs])
        end

        def emit_cmap_gid(label, code, glyph, num_glyphs)
          emit("cmap.glyph_id",
               "cmap #{label} maps U+%04X to GID %d (>= numGlyphs %d)" %
               [code, glyph, num_glyphs])
        end

        # ---------- hmtx ----------

        def validate_hmtx_metrics
          hhea = table_bytes("hhea")
          hmtx = table_bytes("hmtx")
          num_glyphs = maxp_num_glyphs
          return unless hhea && hhea.bytesize >= 36 && hmtx && num_glyphs&.positive?

          metrics = hhea.byteslice(34, 2).unpack1("n")
          if metrics.zero? || metrics > num_glyphs
            emit("hmtx.metric_count",
                 "hhea.numberOfHMetrics is #{metrics} but must be between 1 " \
                 "and maxp.numGlyphs (#{num_glyphs})")
            return
          end
          expected = (4 * metrics) + (2 * (num_glyphs - metrics))
          return if hmtx.bytesize == expected

          emit("hmtx.metric_count",
               "hmtx table is #{hmtx.bytesize} byte(s) but " \
               "hhea.numberOfHMetrics=#{metrics} and maxp.numGlyphs=" \
               "#{num_glyphs} require #{expected}")
        end

        # ---------- COLR / CPAL references ----------

        # COLR structure and references: glyph IDs below maxp.numGlyphs,
        # palette indices below CPAL.numPaletteEntries (0xFFFF is the text
        # foreground colour), paint graphs and LayerList entries that resolve,
        # varIndexBase sequences that do not overflow, sorted base glyph /
        # clip records and non-overlapping clip ranges.
        def validate_colr
          return unless @font.has_table?("COLR")

          colr = load_colr_table
          return unless colr

          num_glyphs = maxp_num_glyphs || 0xFFFF_FFFF
          palette_entries = colr_palette_entries
          colr.validate_references(num_glyphs: num_glyphs,
                                   palette_entries: palette_entries)
            .each { |issue| emit(issue[:location], issue[:message]) }
        end

        # @return [Tables::Colr, nil] nil (with an issue emitted) when the
        #   COLR table cannot be parsed
        def load_colr_table
          @font.table("COLR")
        rescue StandardError => e
          emit("colr.paint",
               "COLR table could not be parsed: #{e.class}: #{e.message}")
          nil
        end

        def colr_palette_entries
          return nil unless @font.has_table?("CPAL")

          @font.table("CPAL").num_palette_entries
        rescue StandardError => e
          emit("colr.palette_index",
               "CPAL table could not be parsed: #{e.class}: #{e.message}")
          nil
        end

        # ---------- GSUB / GPOS / GDEF ----------

        def validate_layout
          @layout_budget = LAYOUT_WORK_LIMIT
          @layout_limit_hit = false
          LAYOUT_TAGS.each do |tag|
            break if capped?("layout.offset")
            next unless @font.has_table?(tag)

            raw = table_bytes(tag)
            next unless raw

            validate_one_layout_table(tag, raw)
          end
        end

        def layout_tick?(tag)
          @layout_budget -= 1
          return true unless @layout_budget.negative?

          unless @layout_limit_hit
            @layout_limit_hit = true
            emit_layout(tag, "table structure validation exceeded the work limit")
          end
          false
        end

        def validate_one_layout_table(tag, raw)
          view = BinaryView.new(raw)
          tag == "GDEF" ? validate_gdef(view) : validate_gsub_gpos(tag, view)
        rescue ParseFailure => e
          emit_layout(tag, "malformed table: #{e.message}")
        end

        def validate_gsub_gpos(tag, view)
          if view.bytesize < 10
            emit_layout(tag, "table is #{view.bytesize} byte(s), shorter " \
                              "than its 10-byte header")
            return
          end

          major = view.u16(0)
          if major != 1
            emit_layout(tag, "majorVersion is #{major} but must be 1")
            return
          end

          validate_gsub_gpos_version(tag, view)
          script_offset = view.u16(4)
          feature_offset = view.u16(6)
          lookup_offset = view.u16(8)
          script_ok = table_offset_ok?(
            tag, view, "scriptListOffset (ScriptList)", script_offset,
            min_bytes: 2
          )
          feature_ok = table_offset_ok?(
            tag, view, "featureListOffset (FeatureList)", feature_offset,
            min_bytes: 2
          )
          lookup_ok = table_offset_ok?(
            tag, view, "lookupListOffset (LookupList)", lookup_offset,
            min_bytes: 2
          )
          extension_type = tag == "GSUB" ? 7 : 9
          lookup_count = if lookup_ok
                           validate_lookup_list(tag, view, lookup_offset,
                                                extension_type)
                         end
          feature_count = if feature_ok
                            validate_feature_list(tag, view, feature_offset,
                                                  lookup_count)
                          end
          if script_ok
            validate_script_list(tag, view, script_offset, feature_count)
          end
        end

        def validate_gsub_gpos_version(tag, view)
          minor = view.u16(2)
          return if minor < 1

          if view.bytesize < 14
            emit_layout(tag, "version 1.#{minor} table is shorter than the " \
                              "14-byte header")
            return
          end
          variations = view.u32(10)
          return if variations.zero?

          table_offset_ok?(tag, view,
                           "featureVariationsOffset (FeatureVariations)",
                           variations, min_bytes: 8)
        end

        def table_offset_ok?(tag, view, label, offset, min_bytes: 1,
                               base: 0, allow_zero: false)
          return true if allow_zero && offset.zero?

          absolute = base + offset
          if offset.positive? && absolute + min_bytes <= view.bytesize
            return true
          end

          emit_layout(tag,
                      "#{label} offset #{offset} (absolute #{absolute}) is " \
                      "outside the table bounds (#{view.bytesize} bytes)")
          false
        end

        def validate_script_list(tag, view, offset, feature_count)
          count = view.u16(offset)
          records_start = offset + 2
          if records_start + (count * 6) > view.bytesize
            emit_layout(tag,
                        "ScriptList declares #{count} script record(s) that " \
                        "extend past table end (#{view.bytesize} bytes)")
            count = (view.bytesize - records_start) / 6
          end
          seen = {}
          count.times do |index|
            break if capped?("layout.offset") || !layout_tick?(tag)

            record = records_start + (index * 6)
            script_tag = view.slice(record, 4)
            script_offset = view.u16(record + 4)
            absolute = offset + script_offset
            next if seen[absolute]

            seen[absolute] = true
            next unless table_offset_ok?(
              tag, view,
              "ScriptList scriptOffsets[#{index}] " \
              "(script '#{printable_tag(script_tag)}')",
              script_offset, min_bytes: 4, base: offset
            )

            validate_script_table(tag, view, absolute, feature_count)
          end
        end

        def validate_script_table(tag, view, script_offset, feature_count)
          default_langsys = view.u16(script_offset)
          langsys_count = view.u16(script_offset + 2)
          records_start = script_offset + 4
          if records_start + (langsys_count * 6) > view.bytesize
            emit_layout(tag,
                        "Script table declares #{langsys_count} LangSys " \
                        "record(s) that extend past table end")
            return
          end
          if default_langsys.positive?
            validate_lang_sys(tag, view, script_offset, default_langsys,
                              "default LangSys", feature_count)
          end
          langsys_count.times do |index|
            break if capped?("layout.offset") || !layout_tick?(tag)

            record = records_start + (index * 6)
            lang_tag = view.slice(record, 4)
            langsys_offset = view.u16(record + 4)
            next unless langsys_offset.positive?

            validate_lang_sys(tag, view, script_offset, langsys_offset,
                              "LangSys '#{printable_tag(lang_tag)}'",
                              feature_count)
          end
        end

        def validate_lang_sys(tag, view, script_offset, langsys_offset, label,
                              total_features)
          absolute = script_offset + langsys_offset
          unless table_offset_ok?(tag, view, label, langsys_offset,
                                  min_bytes: 6, base: script_offset)
            return
          end

          required_feature = view.u16(absolute + 2)
          feature_index_count = view.u16(absolute + 4)
          unless absolute + 6 + (feature_index_count * 2) <= view.bytesize
            emit_layout(tag,
                        "#{label} feature index array (#{feature_index_count} " \
                        "entries) extends past table end")
            return
          end
          return unless total_features

          if required_feature != 0xFFFF && required_feature >= total_features
            emit_layout(tag,
                        "#{label} requiredFeatureIndex #{required_feature} " \
                        "is out of range (featureCount is #{total_features})")
          end
          feature_index_count.times do |index|
            break if capped?("layout.offset") || !layout_tick?(tag)

            idx = view.u16(absolute + 6 + (index * 2))
            next if idx < total_features

            emit_layout(tag,
                        "#{label} feature index #{idx} is out of range " \
                        "(featureCount is #{total_features})")
          end
        end

        def validate_feature_list(tag, view, offset, lookup_count)
          count = view.u16(offset)
          declared_count = count
          records_start = offset + 2
          if records_start + (count * 6) > view.bytesize
            emit_layout(tag,
                        "FeatureList declares #{count} feature record(s) " \
                        "that extend past table end")
            count = (view.bytesize - records_start) / 6
          end
          seen = {}
          count.times do |index|
            break if capped?("layout.offset") || !layout_tick?(tag)

            record = records_start + (index * 6)
            feature_tag = view.slice(record, 4)
            feature_offset = view.u16(record + 4)
            absolute = offset + feature_offset
            next if seen[absolute]

            seen[absolute] = true
            next unless table_offset_ok?(
              tag, view,
              "FeatureList featureOffsets[#{index}] " \
              "(feature '#{printable_tag(feature_tag)}')",
              feature_offset, min_bytes: 4, base: offset
            )

            validate_feature_table(tag, view, absolute, feature_tag,
                                   lookup_count)
          end
          declared_count
        end

        def validate_feature_table(tag, view, feature_offset, feature_tag,
                                   total_lookups)
          params_offset = view.u16(feature_offset)
          lookup_index_count = view.u16(feature_offset + 2)
          unless feature_offset + 4 + (lookup_index_count * 2) <= view.bytesize
            emit_layout(tag,
                        "feature '#{printable_tag(feature_tag)}' lookup " \
                        "index array (#{lookup_index_count} entries) extends " \
                        "past table end")
            return
          end
          validate_feature_lookup_indices(tag, view, feature_offset,
                                          feature_tag, lookup_index_count,
                                          total_lookups)
          return if params_offset.zero?
          return if feature_offset + params_offset < view.bytesize

          emit_layout(tag,
                      "feature '#{printable_tag(feature_tag)}' " \
                      "featureParamsOffset #{params_offset} is outside the " \
                      "table bounds")
        end

        def validate_feature_lookup_indices(tag, view, feature_offset,
                                            feature_tag, count, total_lookups)
          return unless total_lookups

          count.times do |index|
            break if capped?("layout.offset") || !layout_tick?(tag)

            idx = view.u16(feature_offset + 4 + (index * 2))
            next if idx < total_lookups

            emit_layout(tag,
                        "feature '#{printable_tag(feature_tag)}' lookup " \
                        "index #{idx} is out of range (lookupCount is " \
                        "#{total_lookups})")
          end
        end

        def validate_lookup_list(tag, view, offset, extension_type)
          count = view.u16(offset)
          declared_count = count
          offsets_start = offset + 2
          if offsets_start + (count * 2) > view.bytesize
            emit_layout(tag,
                        "LookupList declares #{count} lookup(s) that extend " \
                        "past table end")
            count = (view.bytesize - offsets_start) / 2
          end
          count.times do |index|
            break if capped?("layout.offset") || !layout_tick?(tag)

            lookup_offset = view.u16(offsets_start + (index * 2))
            next unless table_offset_ok?(
              tag, view, "LookupList lookupOffsets[#{index}]",
              lookup_offset, min_bytes: 6, base: offset
            )

            validate_lookup_table(tag, view, offset + lookup_offset, index,
                                  extension_type)
          end
          declared_count
        end

        def validate_lookup_table(tag, view, lookup_offset, index, extension_type)
          lookup_type = view.u16(lookup_offset)
          flags = view.u16(lookup_offset + 2)
          subtable_count = view.u16(lookup_offset + 4)
          offsets_start = lookup_offset + 6
          array_end = offsets_start + (subtable_count * 2)
          if array_end > view.bytesize
            emit_layout(tag,
                        "Lookup[#{index}] subtableOffsets " \
                        "(#{subtable_count} entries) extends past table end")
            return
          end
          if (flags & LOOKUP_FLAG_USE_MARK_FILTERING_SET) != 0 &&
              array_end + 2 > view.bytesize
            emit_layout(tag,
                        "Lookup[#{index}] markFilteringSet offset is outside " \
                        "the table bounds")
          end
          subtable_count.times do |sub_index|
            break if capped?("layout.offset") || !layout_tick?(tag)

            sub_offset = view.u16(offsets_start + (sub_index * 2))
            next unless table_offset_ok?(
              tag, view,
              "Lookup[#{index}] subtableOffsets[#{sub_index}]",
              sub_offset, min_bytes: 2, base: lookup_offset
            )

            validate_extension_subtable(tag, view, lookup_offset + sub_offset,
                                        lookup_type, extension_type)
          end
        end

        def validate_extension_subtable(tag, view, subtable_offset, lookup_type,
                                        extension_type)
          return unless lookup_type == extension_type

          unless view.in_bounds?(subtable_offset, 8)
            emit_layout(tag,
                        "extension lookup subtable at offset " \
                        "#{subtable_offset} is shorter than its 8-byte header")
            return
          end
          format = view.u16(subtable_offset)
          return unless format == 1

          extension_offset = view.u32(subtable_offset + 4)
          target = subtable_offset + extension_offset
          return if target + 2 <= view.bytesize

          emit_layout(tag,
                      "extension lookup offset #{extension_offset} targets " \
                      "#{target}, outside table bounds (#{view.bytesize} bytes)")
        end

        def validate_gdef(view)
          if view.bytesize < 4
            emit_layout("GDEF",
                        "table is #{view.bytesize} byte(s), shorter than its " \
                        "4-byte header")
            return
          end

          major = view.u16(0)
          if major != 1
            emit_layout("GDEF", "majorVersion is #{major} but must be 1")
            return
          end
          minor = view.u16(2)
          unless [0, 2, 3].include?(minor)
            emit_layout("GDEF",
                        "minorVersion is #{minor} but must be 0, 2 or 3")
            return
          end
          header_len = { 0 => 12, 2 => 14, 3 => 18 }.fetch(minor)
          if view.bytesize < header_len
            emit_layout("GDEF",
                        "header is #{view.bytesize} byte(s) but version " \
                        "1.#{minor} needs #{header_len}")
            return
          end

          offsets = gdef_header_offsets(view, minor)
          offsets.each do |label, offset|
            break if capped?("layout.offset")

            table_offset_ok?("GDEF", view, label, offset, min_bytes: 2,
                                                          allow_zero: true)
          end
        end

        def gdef_header_offsets(view, minor)
          offsets = [
            ["glyphClassDefOffset", view.u16(4)],
            ["attachListOffset", view.u16(6)],
            ["ligCaretListOffset", view.u16(8)],
            ["markAttachClassDefOffset", view.u16(10)],
          ]
          offsets.concat(gdef_minor_offsets(view, minor))
          offsets
        end

        def gdef_minor_offsets(view, minor)
          offsets = []
          if minor >= 2
            if view.bytesize < 14
              emit_layout("GDEF", "version 1.#{minor} header is shorter than " \
                                  "14 bytes")
            else
              offsets << ["markGlyphSetsDefOffset", view.u16(12)]
            end
          end
          if minor >= 3
            if view.bytesize < 18
              emit_layout("GDEF", "version 1.#{minor} header is shorter than " \
                                  "18 bytes")
            else
              offsets << ["itemVarStoreOffset", view.u32(14)]
            end
          end
          offsets
        end

        def emit_layout(tag, message)
          emit("layout.offset", "#{tag}: #{message}")
        end
      end
    end
  end
end
