# frozen_string_literal: true

module Fontisan
  module Tables
    # Parser for the 'cmap' (Character to Glyph Index Mapping) table
    #
    # The cmap table maps character codes to glyph indices. It supports
    # multiple encoding formats to accommodate different character sets and
    # Unicode planes.
    #
    # This implementation focuses on:
    # - Format 4: Segment mapping for BMP (Basic Multilingual Plane, U+0000-U+FFFF)
    # - Format 12: Segmented coverage for full Unicode support
    #
    # Reference: OpenType specification, cmap table
    class Cmap < Binary::BaseRecord
      extend Registered

      register_tag "cmap"
      # Platform IDs
      PLATFORM_UNICODE = 0
      PLATFORM_MACINTOSH = 1
      PLATFORM_MICROSOFT = 3

      # Last Unicode scalar; bounds format 12 group spans.
      MAX_CODEPOINT = 0x10FFFF

      # Microsoft Encoding IDs
      ENC_MS_UNICODE_BMP = 1    # Unicode BMP (UCS-2)
      ENC_MS_UNICODE_UCS4 = 10  # Unicode full repertoire (UCS-4)

      # Encoding-record preference for the best Unicode subtable: format 12
      # `(3,10)` / `(0,6)` / `(0,4)` over format 4 `(3,1)`, then the remaining
      # Unicode encodings (fontTools getBestCmap; the engine's
      # `BEST_PREFERENCE`).
      BEST_UNICODE_PREFERENCE = [
        [PLATFORM_MICROSOFT, ENC_MS_UNICODE_UCS4],
        [PLATFORM_UNICODE, 6],
        [PLATFORM_UNICODE, 4],
        [PLATFORM_MICROSOFT, ENC_MS_UNICODE_BMP],
        [PLATFORM_UNICODE, 3],
        [PLATFORM_UNICODE, 2],
        [PLATFORM_UNICODE, 1],
        [PLATFORM_UNICODE, 0],
      ].freeze

      endian :big

      uint16 :version
      uint16 :num_tables
      rest :remaining_data

      # Parse encoding records and subtables
      def unicode_mappings
        @unicode_mappings ||= parse_mappings
      end

      # Best Unicode mappings: format 12 is preferred over format 4, then the
      # encoding preference order (the selection glyph lookup, coverage and
      # text shaping use). {#unicode_mappings} keeps the read-golden
      # `(3,10) -> (3,1) -> platform 0` order.
      def best_unicode_mappings
        @best_unicode_mappings ||= parse_mappings(best: true)
      end

      # Parse all encoding records and extract Unicode mappings
      #
      # @param best [Boolean] use the fontTools best-subtable selection
      def parse_mappings(best: false)
        mappings = {}

        # Get the full binary data
        data = to_binary_s

        # Read encoding records
        records = read_encoding_records(data)

        # Try to find the best Unicode subtable. The legacy selection prefers
        # Microsoft Unicode UCS-4 (3,10), then BMP (3,1), then platform 0;
        # the best selection prefers format 12 over format 4.
        subtable_data = if best
                          best_unicode_subtable(records, data)
                        else
                          find_best_unicode_subtable(records, data)
                        end

        return mappings unless subtable_data

        # Parse the subtable based on its format
        format = subtable_data[0, 2].unpack1("n")

        case format
        when 4
          parse_format_4(subtable_data, mappings)
        when 12
          parse_format_12(subtable_data, mappings)
        end

        mappings
      end

      # Read encoding records from the beginning of the table
      def read_encoding_records(data)
        records = []
        offset = 4 # Skip version and numTables

        num_tables.times do
          break if offset + 8 > data.length

          platform_id = data[offset, 2].unpack1("n")
          encoding_id = data[offset + 2, 2].unpack1("n")
          subtable_offset = data[offset + 4, 4].unpack1("N")

          records << {
            platform_id: platform_id,
            encoding_id: encoding_id,
            offset: subtable_offset,
          }

          offset += 8
        end

        records
      end

      # Find the best Unicode subtable from encoding records
      def find_best_unicode_subtable(records, data)
        # Try in priority order: UCS-4, BMP, Unicode
        find_ucs4_subtable(records, data) ||
          find_bmp_subtable(records, data) ||
          find_unicode_subtable(records, data)
      end

      # Best Unicode subtable: a format 12 subtable wins over format 4, then
      # the [BEST_UNICODE_PREFERENCE] order, then record order.
      def best_unicode_subtable(records, data)
        best = nil
        records.each do |record|
          subtable = extract_subtable_data(record, data)
          next unless subtable && subtable.length >= 2

          format = subtable[0, 2].unpack1("n")
          next unless [4, 12].include?(format)

          rank = [format == 12 ? 0 : 1, preference_rank(record)]
          best = [rank, subtable] if best.nil? || (rank <=> best[0]).negative?
        end
        best&.last
      end

      # Position of an encoding record in [BEST_UNICODE_PREFERENCE].
      def preference_rank(record)
        BEST_UNICODE_PREFERENCE.index([record[:platform_id], record[:encoding_id]]) ||
          BEST_UNICODE_PREFERENCE.length
      end

      # Find Microsoft Unicode UCS-4 subtable (full Unicode)
      def find_ucs4_subtable(records, data)
        record = records.find do |r|
          r[:platform_id] == PLATFORM_MICROSOFT &&
            r[:encoding_id] == ENC_MS_UNICODE_UCS4
        end
        extract_subtable_data(record, data)
      end

      # Find Microsoft Unicode BMP subtable
      def find_bmp_subtable(records, data)
        record = records.find do |r|
          r[:platform_id] == PLATFORM_MICROSOFT &&
            r[:encoding_id] == ENC_MS_UNICODE_BMP
        end
        extract_subtable_data(record, data)
      end

      # Find Unicode platform subtable (any encoding)
      def find_unicode_subtable(records, data)
        record = records.find { |r| r[:platform_id] == PLATFORM_UNICODE }
        extract_subtable_data(record, data)
      end

      # Extract subtable data if record exists and offset is valid
      def extract_subtable_data(record, data)
        return nil unless record
        return nil unless record[:offset] < data.length

        data[record[:offset]..]
      end

      # Parse Format 4 subtable (segment mapping to delta values)
      # Format 4 is the most common format for BMP Unicode fonts
      # rubocop:disable Metrics/MethodLength
      # rubocop:disable Metrics/CyclomaticComplexity
      # rubocop:disable Metrics/PerceivedComplexity
      def parse_format_4(data, mappings)
        return if data.length < 14

        # Format 4 header
        format = data[0, 2].unpack1("n")
        return unless format == 4

        length = data[2, 2].unpack1("n")
        return if length > data.length

        seg_count_x2 = data[6, 2].unpack1("n")
        seg_count = seg_count_x2 / 2

        # Arrays start at offset 14
        offset = 14

        # Read endCode array
        end_codes = []
        seg_count.times do
          break if offset + 2 > length

          end_codes << data[offset, 2].unpack1("n")
          offset += 2
        end

        # Skip reservedPad (2 bytes)
        offset += 2

        # Read startCode array
        start_codes = []
        seg_count.times do
          break if offset + 2 > length

          start_codes << data[offset, 2].unpack1("n")
          offset += 2
        end

        # Read idDelta array
        id_deltas = []
        seg_count.times do
          break if offset + 2 > length

          id_deltas << data[offset, 2].unpack1("n")
          offset += 2
        end

        # Read idRangeOffset array
        id_range_offsets = []
        id_range_offset_pos = offset
        seg_count.times do
          break if offset + 2 > length

          id_range_offsets << data[offset, 2].unpack1("n")
          offset += 2
        end

        # Process each segment
        seg_count.times do |i|
          start_code = start_codes[i]
          end_code = end_codes[i]
          id_delta = id_deltas[i]
          id_range_offset = id_range_offsets[i]

          # A segmentCount past the arrays inside the declared length leaves
          # the later arrays short: skip the cut segment (was NoMethodError).
          next if [start_code, end_code, id_delta, id_range_offset].any?(&:nil?)

          # Skip the final segment (0xFFFF)
          next if start_code == 0xFFFF

          if id_range_offset.zero?
            # Use idDelta directly
            (start_code..end_code).each do |code|
              glyph_index = (code + id_delta) & 0xFFFF
              mappings[code] = glyph_index if glyph_index != 0
            end
          else
            # Use glyphIdArray
            (start_code..end_code).each do |code|
              # Calculate position in glyphIdArray
              array_offset = id_range_offset_pos + (i * 2) + id_range_offset
              array_offset += (code - start_code) * 2

              next if array_offset + 2 > length

              glyph_index = data[array_offset, 2].unpack1("n")
              next if glyph_index.zero?

              glyph_index = (glyph_index + id_delta) & 0xFFFF
              mappings[code] = glyph_index if glyph_index != 0
            end
          end
        end
      end
      # rubocop:enable Metrics/MethodLength
      # rubocop:enable Metrics/CyclomaticComplexity
      # rubocop:enable Metrics/PerceivedComplexity

      # Parse Format 12 subtable (segmented coverage)
      # Format 12 supports full Unicode range
      def parse_format_12(data, mappings)
        header = parse_format_12_header(data)
        return unless header

        parse_format_12_groups(data, header[:num_groups], header[:length],
                               mappings)
      end

      # Parse Format 12 header
      def parse_format_12_header(data)
        return nil if data.length < 16

        format = data[0, 2].unpack1("n")
        return nil unless format == 12

        length = data[4, 4].unpack1("N")
        return nil if length > data.length

        num_groups = data[12, 4].unpack1("N")

        { length: length, num_groups: num_groups }
      end

      # Parse Format 12 sequential map groups
      def parse_format_12_groups(data, num_groups, length, mappings)
        offset = 16
        num_groups.times do
          break if offset + 12 > length

          start_char_code = data[offset, 4].unpack1("N")
          end_char_code = data[offset + 4, 4].unpack1("N")
          start_glyph_id = data[offset + 8, 4].unpack1("N")

          map_character_range(start_char_code, end_char_code, start_glyph_id,
                              mappings)

          offset += 12
        end
      end

      # Map a range of characters to glyphs
      # The end is clamped to the last Unicode scalar: a fuzzed group spanning
      # the u32 range would otherwise loop for minutes (same bound as the Rust
      # engine's cmap parser).
      def map_character_range(start_char, end_char, start_glyph, mappings)
        (start_char..[end_char, MAX_CODEPOINT].min).each do |code|
          glyph_index = start_glyph + (code - start_char)
          mappings[code] = glyph_index if glyph_index != 0
        end
      end

      # Validation helper: Check if version is valid
      #
      # cmap version should be 0
      #
      # @return [Boolean] True if version is 0
      def valid_version?
        version.zero?
      end

      # Validation helper: Check if at least one subtable exists
      #
      # @return [Boolean] True if num_tables > 0
      def has_subtables?
        num_tables&.positive?
      end

      # Validation helper: Check if Unicode mapping exists
      #
      # @return [Boolean] True if Unicode mappings are present
      def has_unicode_mapping?
        !unicode_mappings.nil? && !unicode_mappings.empty?
      end

      # Validation helper: Check if BMP coverage exists
      #
      # Checks if the Basic Multilingual Plane (U+0000-U+FFFF) has mappings
      #
      # @return [Boolean] True if BMP characters are mapped
      def has_bmp_coverage?
        mappings = unicode_mappings
        return false if mappings.nil? || mappings.empty?

        # Check if any BMP characters (0x0000-0xFFFF) are mapped
        mappings.keys.any? { |code| code.between?(0x0000, 0xFFFF) }
      end

      # Validation helper: Check if required characters are mapped
      #
      # Checks for essential characters like space (U+0020)
      #
      # @param required_chars [Array<Integer>] Character codes that must be present
      # @return [Boolean] True if all required characters are mapped
      def has_required_characters?(*required_chars)
        mappings = unicode_mappings
        return false if mappings.nil?

        required_chars.all? { |code| mappings.key?(code) }
      end

      # Validation helper: Check if format 4 subtable exists
      #
      # Format 4 is the minimum requirement for Unicode BMP support
      #
      # @return [Boolean] True if format 4 subtable is found
      def has_format_4_subtable?
        data = to_binary_s
        records = read_encoding_records(data)

        records.any? do |record|
          subtable_data = extract_subtable_data(record, data)
          next false unless subtable_data && subtable_data.length >= 2

          format = subtable_data[0, 2].unpack1("n")
          format == 4
        end
      rescue StandardError
        false
      end

      # Distinct subtable formats present in this cmap, sorted ascending.
      #
      # Each encoding record's subtable begins with a uint16 format tag.
      # Returns the unique set of those formats across all records. Useful
      # for audit reports that need to record which cmap subtables
      # contributed to the Unicode mappings.
      #
      # @return [Array<Integer>] sorted unique format numbers
      def subtable_formats
        data = to_binary_s
        records = read_encoding_records(data)

        formats = records.filter_map do |record|
          subtable_data = extract_subtable_data(record, data)
          next nil unless subtable_data && subtable_data.length >= 2

          subtable_data[0, 2].unpack1("n")
        end

        formats.uniq.sort
      rescue StandardError
        []
      end

      # Validation helper: Check if glyph indices are within bounds
      #
      # @param max_glyph_id [Integer] Maximum valid glyph ID from maxp table
      # @return [Boolean] True if all mapped glyph IDs are valid
      def valid_glyph_indices?(max_glyph_id)
        mappings = unicode_mappings
        return true if mappings.nil? || mappings.empty?

        mappings.values.all? do |glyph_id|
          glyph_id >= 0 && glyph_id < max_glyph_id
        end
      end
    end
  end
end
