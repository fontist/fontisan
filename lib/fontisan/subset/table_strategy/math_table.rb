# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # MATH strategy.
      #
      # MATH stores glyph IDs in:
      #   - MathVariants coverages, MathGlyphConstruction variant glyphs,
      #     and GlyphAssembly part glyphs;
      #   - MathGlyphInfo coverages (italics correction, top accent,
      #     extended shapes, math kern).
      #
      # The table is rebuilt from its parsed structures with remapped glyph
      # IDs. MathValueRecord DeviceTable offsets are cleared (device tables
      # are optional rendering corrections); all values are preserved.
      # MathVariants variant/assembly glyphs are added to the glyph closure
      # so retained constructions stay complete.
      class MathTable
        TAG = "MATH"
        HEADER_SIZE = 10
        CONSTANTS_SIZE = 214
        CONSTANTS_RECORD_START = 8
        CONSTANTS_RECORD_COUNT = 51

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          version, constants_off, glyph_info_off, variants_off = parse_header(data, TAG)
          if constants_off.zero? || glyph_info_off.zero? || variants_off.zero?
            RawBytes.fail!(TAG, "MATH header has a null offset")
          end
          mapping = context.mapping

          constants = subset_constants(data, constants_off)
          glyph_info = subset_glyph_info(data, glyph_info_off, mapping)
          variants = subset_variants(data, variants_off, mapping)

          assemble(version, constants, glyph_info, variants)
        end

        # Expand +glyphs+ with variant and assembly-part glyphs of the
        # retained MathVariants coverage entries.
        def self.closure_glyphs(raw, glyphs, num_glyphs)
          _version, _constants_off, _glyph_info_off, variants_off = parse_header(raw, TAG)
          return if variants_off.zero?

          vert_cov_off = RawBytes.u16(raw, variants_off + 2, TAG)
          horiz_cov_off = RawBytes.u16(raw, variants_off + 4, TAG)
          vert_count = RawBytes.u16(raw, variants_off + 6, TAG)
          horiz_count = RawBytes.u16(raw, variants_off + 8, TAG)
          pairs = []
          pairs << [vert_cov_off, vert_count, variants_off + 10] if vert_count.positive?
          if horiz_count.positive?
            pairs << [horiz_cov_off, horiz_count,
                      variants_off + 10 + (vert_count * 2)]
          end

          loop do
            added = false
            pairs.each do |cov_off, count, offsets_abs|
              next if cov_off.zero?

              coverage = read_coverage(raw, variants_off + cov_off, TAG)
              if coverage.size != count
                RawBytes.fail!(TAG, "MathVariants coverage count mismatch")
              end

              count.times do |i|
                gid = coverage[i]
                next unless glyphs[gid]

                construction_off = RawBytes.u16(raw, offsets_abs + (i * 2), TAG)
                next if construction_off.zero?

                refs = construction_glyph_refs(raw, variants_off + construction_off)
                refs.each do |ref|
                  if ref >= num_glyphs
                    RawBytes.fail!(TAG, "variant glyph #{ref} >= numGlyphs")
                  end

                  next if glyphs[ref]

                  glyphs[ref] = true
                  added = true
                end
              end
            end
            break unless added
          end
        end

        def self.validate(data, num_glyphs:, tag: TAG)
          _version, constants_off, glyph_info_off, variants_off = parse_header(data, tag)
          validate_constants(data, constants_off, tag) unless constants_off.zero?
          validate_glyph_info(data, glyph_info_off, num_glyphs, tag) unless glyph_info_off.zero?
          validate_variants(data, variants_off, num_glyphs, tag) unless variants_off.zero?
        end

        class << self
          private

          # ---------- shared readers ----------

          def parse_header(data, tag)
            RawBytes.fail!(tag, "table too short") if data.bytesize < HEADER_SIZE
            version = RawBytes.u32(data, 0, tag)
            RawBytes.fail!(tag, "unsupported MATH version 0x#{version.to_s(16)}") unless version == 0x00010000

            [version, RawBytes.u16(data, 4, tag), RawBytes.u16(data, 6, tag),
             RawBytes.u16(data, 8, tag)]
          end

          def require_range(data, abs, len, tag)
            if abs.negative? || len.negative? || abs + len > data.bytesize
              RawBytes.fail!(tag, "range [#{abs}, #{abs + len}) outside table")
            end
          end

          def read_coverage(data, abs, tag)
            require_range(data, abs, 4, tag)
            format = RawBytes.u16(data, abs, tag)
            case format
            when 1
              count = RawBytes.u16(data, abs + 2, tag)
              require_range(data, abs, 4 + (count * 2), tag)
              glyphs = Array.new(count) do |i|
                RawBytes.u16(data, abs + 4 + (i * 2), tag)
              end
            when 2
              count = RawBytes.u16(data, abs + 2, tag)
              require_range(data, abs, 4 + (count * 6), tag)
              glyphs = []
              expected_index = 0
              count.times do |i|
                rec = abs + 4 + (i * 6)
                start_g = RawBytes.u16(data, rec, tag)
                end_g = RawBytes.u16(data, rec + 2, tag)
                start_index = RawBytes.u16(data, rec + 4, tag)
                RawBytes.fail!(tag, "Coverage range start exceeds end") if end_g < start_g
                RawBytes.fail!(tag, "Coverage range index mismatch") if start_index != expected_index

                (start_g..end_g).each do |g|
                  glyphs << g
                  expected_index += 1
                end
              end
            else
              RawBytes.fail!(tag, "unsupported Coverage format #{format}")
            end
            glyphs.each_cons(2) do |prev, curr|
              RawBytes.fail!(tag, "Coverage glyphs are not strictly sorted") if curr <= prev
            end
            glyphs
          end

          def coverage_bytes(glyphs, tag)
            RawBytes.fail!(tag, "too many coverage glyphs") if glyphs.size > 0xFFFF
            out = String.new(encoding: Encoding::BINARY)
            RawBytes.p16(out, 1, tag)
            RawBytes.p16(out, glyphs.size, tag)
            glyphs.each { |g| RawBytes.p16(out, g, tag) }
            out
          end

          def subset_coverage(data, abs, mapping, tag)
            glyphs = read_coverage(data, abs, tag)
            glyphs.filter_map do |old_gid|
              new_gid = mapping.new_id(old_gid)
              [old_gid, new_gid] if new_gid
            end
          end

          def read_value_record(data, abs, tag)
            require_range(data, abs, 4, tag)
            RawBytes.i16(data, abs, tag)
          end

          # ---------- MathConstants ----------

          def subset_constants(data, abs)
            require_range(data, abs, CONSTANTS_SIZE, TAG)
            bytes = data.byteslice(abs, CONSTANTS_SIZE).dup
            bytes = bytes.b
            CONSTANTS_RECORD_COUNT.times do |i|
              off = CONSTANTS_RECORD_START + (i * 4) + 2
              bytes[off, 2] = [0].pack("n")
            end
            bytes
          end

          def validate_constants(data, abs, tag)
            require_range(data, abs, CONSTANTS_SIZE, tag)
          end

          # ---------- MathGlyphInfo ----------

          def subset_glyph_info(data, abs, mapping)
            require_range(data, abs, 8, TAG)
            italics_off = RawBytes.u16(data, abs, TAG)
            accent_off = RawBytes.u16(data, abs + 2, TAG)
            extended_off = RawBytes.u16(data, abs + 4, TAG)
            kern_off = RawBytes.u16(data, abs + 6, TAG)

            italics = italics_off.zero? ? nil : subset_value_coverage(data, abs + italics_off, mapping)
            accent = accent_off.zero? ? nil : subset_value_coverage(data, abs + accent_off, mapping)
            extended = extended_off.zero? ? nil : subset_coverage_bytes(data, abs + extended_off, mapping)
            kern = kern_off.zero? ? nil : subset_kern_info(data, abs + kern_off, mapping)

            out = String.new(encoding: Encoding::BINARY)
            pos = 8
            absolute_offsets = [italics, accent, extended, kern].map do |bytes|
              next 0 unless bytes

              at = pos
              pos += bytes.bytesize
              at
            end
            absolute_offsets.each { |off| RawBytes.p16(out, off, TAG) }
            [italics, accent, extended, kern].each { |bytes| out << bytes if bytes }
            out
          end

          # MathItalicsCorrectionInfo / MathTopAccentAttachment share the
          # layout: coverageOffset, count, MathValueRecord[count].
          def subset_value_coverage(data, abs, mapping)
            require_range(data, abs, 4, TAG)
            coverage_off = RawBytes.u16(data, abs, TAG)
            count = RawBytes.u16(data, abs + 2, TAG)
            RawBytes.fail!(TAG, "value coverage offset is null") if coverage_off.zero?
            require_range(data, abs, 4 + (count * 4), TAG)
            pairs = subset_coverage(data, abs + coverage_off, mapping, TAG)
            return nil if pairs.empty?

            source_coverage = read_coverage(data, abs + coverage_off, TAG)
            values = pairs.map do |old_gid, _new_gid|
              index = source_coverage.index(old_gid)
              read_value_record(data, abs + 4 + (index * 4), TAG)
            end
            glyphs = pairs.map(&:last)
            cov = coverage_bytes(glyphs, TAG)
            out = String.new(encoding: Encoding::BINARY)
            RawBytes.p16(out, 4 + (pairs.size * 4), TAG)
            RawBytes.p16(out, pairs.size, TAG)
            values.each do |value|
              out << [value].pack("s>") << [0].pack("n")
            end
            out << cov
            out
          end

          def coverage_index_of(data, abs, glyph)
            read_coverage(data, abs, TAG).index(glyph)
          end

          def subset_coverage_bytes(data, abs, mapping)
            pairs = subset_coverage(data, abs, mapping, TAG)
            return nil if pairs.empty?

            coverage_bytes(pairs.map(&:last), TAG)
          end

          def subset_kern_info(data, abs, mapping)
            require_range(data, abs, 4, TAG)
            coverage_off = RawBytes.u16(data, abs, TAG)
            count = RawBytes.u16(data, abs + 2, TAG)
            RawBytes.fail!(TAG, "MathKernInfo coverage offset is null") if coverage_off.zero?
            require_range(data, abs, 4 + (count * 8), TAG)
            coverage = read_coverage(data, abs + coverage_off, TAG)
            if coverage.size != count
              RawBytes.fail!(TAG, "MathKernInfo coverage count mismatch")
            end

            entries = []
            count.times do |i|
              old_gid = coverage[i]
              new_gid = mapping.new_id(old_gid)
              next unless new_gid

              rec = abs + 4 + (i * 8)
              slants = Array.new(4) do |s|
                off = RawBytes.u16(data, rec + (s * 2), TAG)
                off.zero? ? nil : normalize_math_kern(data, abs + off)
              end
              entries << { new_gid: new_gid, slants: slants }
            end
            return nil if entries.empty?

            cov = coverage_bytes(entries.map { |e| e[:new_gid] }, TAG)
            header_size = 4 + (entries.size * 8)
            body = String.new(encoding: Encoding::BINARY)
            pos = header_size + cov.bytesize
            kern_offsets_cache = {}
            out_offsets = entries.map do |entry|
              entry[:slants].map do |bytes|
                next 0 unless bytes

                at = pos
                key = bytes
                if kern_offsets_cache.key?(key)
                  kern_offsets_cache[key]
                else
                  kern_offsets_cache[key] = at
                  pos += bytes.bytesize
                  at
                end
              end
            end
            # Append each unique MathKern table once, in first-seen order.
            seen = {}
            header = String.new(encoding: Encoding::BINARY)
            RawBytes.p16(header, header_size, TAG)
            RawBytes.p16(header, entries.size, TAG)
            out_offsets.each { |slants| slants.each { |off| RawBytes.p16(header, off, TAG) } }
            out = String.new(encoding: Encoding::BINARY)
            out << header << cov
            entries.each_with_index do |entry, idx|
              entry[:slants].each_with_index do |bytes, s|
                next unless bytes

                off = out_offsets[idx][s]
                next if seen[off]

                seen[off] = true
                body << bytes
              end
            end
            out << body
          end

          def normalize_math_kern(data, abs)
            require_range(data, abs, 2, TAG)
            height_count = RawBytes.u16(data, abs, TAG)
            require_range(data, abs, 2 + (height_count * 4) + ((height_count + 1) * 4), TAG)
            out = String.new(encoding: Encoding::BINARY)
            RawBytes.p16(out, height_count, TAG)
            heights = Array.new(height_count) do |i|
              RawBytes.i16(data, abs + 2 + (i * 4), TAG)
            end
            kerns = Array.new(height_count + 1) do |i|
              RawBytes.i16(data, abs + 2 + (height_count * 4) + (i * 4), TAG)
            end
            heights.each { |v| out << [v].pack("s>") << [0].pack("n") }
            kerns.each { |v| out << [v].pack("s>") << [0].pack("n") }
            out
          end

          # ---------- MathVariants ----------

          def subset_variants(data, abs, mapping)
            require_range(data, abs, 10, TAG)
            min_overlap = RawBytes.u16(data, abs, TAG)
            vert_cov_off = RawBytes.u16(data, abs + 2, TAG)
            horiz_cov_off = RawBytes.u16(data, abs + 4, TAG)
            vert_count = RawBytes.u16(data, abs + 6, TAG)
            horiz_count = RawBytes.u16(data, abs + 8, TAG)
            vert_offsets_abs = abs + 10
            horiz_offsets_abs = vert_offsets_abs + (vert_count * 2)
            require_range(data, abs, 10 + (vert_count * 2) + (horiz_count * 2), TAG)

            vert = subset_construction_list(data, abs, vert_cov_off, vert_count,
                                            vert_offsets_abs, mapping)
            horiz = subset_construction_list(data, abs, horiz_cov_off, horiz_count,
                                             horiz_offsets_abs, mapping)
            build_variants(min_overlap, vert, horiz)
          end

          def subset_construction_list(data, base, cov_off, count, offsets_abs, mapping)
            return { coverage: nil, constructions: [], count: 0 } if count.zero?

            RawBytes.fail!(TAG, "MathVariants coverage offset is null") if cov_off.zero?
            coverage = read_coverage(data, base + cov_off, TAG)
            if coverage.size != count
              RawBytes.fail!(TAG, "MathVariants coverage count mismatch")
            end

            constructions = []
            new_gids = []
            count.times do |i|
              old_gid = coverage[i]
              next unless mapping.new_id(old_gid)

              off = RawBytes.u16(data, offsets_abs + (i * 2), TAG)
              RawBytes.fail!(TAG, "null MathGlyphConstruction offset") if off.zero?
              bytes = subset_construction(data, base + off, mapping)
              next unless bytes

              new_gids << mapping.new_id(old_gid)
              constructions << bytes
            end
            return { coverage: nil, constructions: [], count: 0 } if constructions.empty?

            cov = coverage_bytes(new_gids, TAG)
            { coverage: cov, constructions: constructions, count: constructions.size }
          end

          def subset_construction(data, abs, mapping)
            require_range(data, abs, 4, TAG)
            assembly_off = RawBytes.u16(data, abs, TAG)
            variant_count = RawBytes.u16(data, abs + 2, TAG)
            require_range(data, abs, 4 + (variant_count * 4), TAG)
            variants = []
            variant_count.times do |i|
              rec = abs + 4 + (i * 4)
              old_gid = RawBytes.u16(data, rec, TAG)
              advance = RawBytes.u16(data, rec + 2, TAG)
              new_gid = mapping.new_id(old_gid)
              variants << [new_gid, advance] if new_gid
            end
            assembly = if assembly_off.positive?
                         subset_assembly(data, abs + assembly_off, mapping)
                       end
            return nil if variants.empty? && assembly.nil?

            out = String.new(encoding: Encoding::BINARY)
            header_size = 4 + (variants.size * 4)
            RawBytes.p16(out, assembly ? header_size : 0, TAG)
            RawBytes.p16(out, variants.size, TAG)
            variants.each { |gid, adv| out << [gid, adv].pack("nn") }
            out << assembly if assembly
            out
          end

          def subset_assembly(data, abs, mapping)
            require_range(data, abs, 6, TAG)
            value = RawBytes.i16(data, abs, TAG)
            part_count = RawBytes.u16(data, abs + 4, TAG)
            require_range(data, abs, 6 + (part_count * 10), TAG)
            return nil if part_count.zero?

            parts = Array.new(part_count) do |i|
              rec = abs + 6 + (i * 10)
              old_gid = RawBytes.u16(data, rec, TAG)
              new_gid = mapping.new_id(old_gid)
              return nil unless new_gid

              [new_gid, data.byteslice(rec + 2, 8)]
            end
            out = String.new(encoding: Encoding::BINARY)
            out << [value].pack("s>") << [0].pack("n")
            RawBytes.p16(out, parts.size, TAG)
            parts.each { |gid, rest| out << [gid].pack("n") << rest }
            out
          end

          def build_variants(min_overlap, vert, horiz)
            header_size = 10 + (vert[:count] * 2) + (horiz[:count] * 2)
            pos = header_size
            vert_cov_off = 0
            if vert[:coverage]
              vert_cov_off = pos
              pos += vert[:coverage].bytesize
            end
            horiz_cov_off = 0
            if horiz[:coverage]
              horiz_cov_off = pos
              pos += horiz[:coverage].bytesize
            end
            vert_offsets = vert[:constructions].map do |bytes|
              at = pos
              pos += bytes.bytesize
              at
            end
            horiz_offsets = horiz[:constructions].map do |bytes|
              at = pos
              pos += bytes.bytesize
              at
            end

            out = String.new(encoding: Encoding::BINARY)
            RawBytes.p16(out, min_overlap, TAG)
            RawBytes.p16(out, vert_cov_off, TAG)
            RawBytes.p16(out, horiz_cov_off, TAG)
            RawBytes.p16(out, vert[:count], TAG)
            RawBytes.p16(out, horiz[:count], TAG)
            vert_offsets.each { |off| RawBytes.p16(out, off, TAG) }
            horiz_offsets.each { |off| RawBytes.p16(out, off, TAG) }
            out << vert[:coverage] if vert[:coverage]
            out << horiz[:coverage] if horiz[:coverage]
            vert[:constructions].each { |bytes| out << bytes }
            horiz[:constructions].each { |bytes| out << bytes }
            out
          end

          # ---------- assembly / validation ----------

          def construction_glyph_refs(data, abs)
            require_range(data, abs, 4, TAG)
            assembly_off = RawBytes.u16(data, abs, TAG)
            variant_count = RawBytes.u16(data, abs + 2, TAG)
            require_range(data, abs, 4 + (variant_count * 4), TAG)
            refs = Array.new(variant_count) do |i|
              RawBytes.u16(data, abs + 4 + (i * 4), TAG)
            end
            return refs if assembly_off.zero?

            asm = abs + assembly_off
            require_range(data, asm, 6, TAG)
            _value = RawBytes.i16(data, asm, TAG)
            part_count = RawBytes.u16(data, asm + 4, TAG)
            require_range(data, asm, 6 + (part_count * 10), TAG)
            part_count.times do |i|
              refs << RawBytes.u16(data, asm + 6 + (i * 10), TAG)
            end
            refs
          end

          def assemble(version, constants, glyph_info, variants)
            out = String.new(encoding: Encoding::BINARY)
            out << [version].pack("N")
            constants_off = constants ? HEADER_SIZE : 0
            glyph_info_off = if glyph_info
                               HEADER_SIZE + (constants ? constants.bytesize : 0)
                             end
            variants_off = if variants
                             HEADER_SIZE + (constants ? constants.bytesize : 0) +
                               (glyph_info ? glyph_info.bytesize : 0)
                           end
            RawBytes.p16(out, constants_off, TAG)
            RawBytes.p16(out, glyph_info_off || 0, TAG)
            RawBytes.p16(out, variants_off || 0, TAG)
            out << constants if constants
            out << glyph_info if glyph_info
            out << variants if variants
            out
          end

          def validate_glyph_info(data, abs, num_glyphs, tag)
            require_range(data, abs, 8, tag)
            italics_off = RawBytes.u16(data, abs, tag)
            accent_off = RawBytes.u16(data, abs + 2, tag)
            extended_off = RawBytes.u16(data, abs + 4, tag)
            kern_off = RawBytes.u16(data, abs + 6, tag)
            validate_value_coverage(data, abs + italics_off, num_glyphs, tag) if italics_off.positive?
            validate_value_coverage(data, abs + accent_off, num_glyphs, tag) if accent_off.positive?
            validate_coverage(data, abs + extended_off, num_glyphs, tag) if extended_off.positive?
            validate_kern_info(data, abs + kern_off, num_glyphs, tag) if kern_off.positive?
          end

          def validate_value_coverage(data, abs, num_glyphs, tag)
            require_range(data, abs, 4, tag)
            coverage_off = RawBytes.u16(data, abs, tag)
            count = RawBytes.u16(data, abs + 2, tag)
            RawBytes.fail!(tag, "null coverage offset") if coverage_off.zero?
            require_range(data, abs, 4 + (count * 4), tag)
            coverage = validate_coverage(data, abs + coverage_off, num_glyphs, tag)
            RawBytes.fail!(tag, "coverage count mismatch") unless coverage.size == count
          end

          def validate_coverage(data, abs, num_glyphs, tag)
            glyphs = read_coverage(data, abs, tag)
            glyphs.each do |gid|
              RawBytes.fail!(tag, "coverage glyph #{gid} >= numGlyphs") if gid >= num_glyphs
            end
            glyphs
          end

          def validate_kern_info(data, abs, num_glyphs, tag)
            require_range(data, abs, 4, tag)
            coverage_off = RawBytes.u16(data, abs, tag)
            count = RawBytes.u16(data, abs + 2, tag)
            RawBytes.fail!(tag, "null MathKernInfo coverage offset") if coverage_off.zero?
            require_range(data, abs, 4 + (count * 8), tag)
            coverage = validate_coverage(data, abs + coverage_off, num_glyphs, tag)
            RawBytes.fail!(tag, "MathKernInfo count mismatch") unless coverage.size == count
            count.times do |i|
              rec = abs + 4 + (i * 8)
              RawBytes.u16(data, rec, tag)
              RawBytes.u16(data, rec + 2, tag)
              RawBytes.u16(data, rec + 4, tag)
              RawBytes.u16(data, rec + 6, tag)
              4.times do |s|
                off = RawBytes.u16(data, rec + (s * 2), tag)
                next if off.zero?

                kern = abs + off
                require_range(data, kern, 2, tag)
                height_count = RawBytes.u16(data, kern, tag)
                require_range(data, kern, 2 + (height_count * 4) + ((height_count + 1) * 4), tag)
              end
            end
          end

          def validate_variants(data, abs, num_glyphs, tag)
            require_range(data, abs, 10, tag)
            RawBytes.u16(data, abs, tag)
            vert_cov_off = RawBytes.u16(data, abs + 2, tag)
            horiz_cov_off = RawBytes.u16(data, abs + 4, tag)
            vert_count = RawBytes.u16(data, abs + 6, tag)
            horiz_count = RawBytes.u16(data, abs + 8, tag)
            require_range(data, abs, 10 + (vert_count * 2) + (horiz_count * 2), tag)
            validate_construction_list(data, abs, vert_cov_off, vert_count,
                                       abs + 10, num_glyphs, tag)
            validate_construction_list(data, abs, horiz_cov_off, horiz_count,
                                       abs + 10 + (vert_count * 2), num_glyphs, tag)
          end

          def validate_construction_list(data, base, cov_off, count, offsets_abs,
                                         num_glyphs, tag)
            return if count.zero?

            RawBytes.fail!(tag, "null variant coverage offset") if cov_off.zero?
            coverage = validate_coverage(data, base + cov_off, num_glyphs, tag)
            RawBytes.fail!(tag, "MathVariants coverage count mismatch") unless coverage.size == count
            count.times do |i|
              off = RawBytes.u16(data, offsets_abs + (i * 2), tag)
              RawBytes.fail!(tag, "null MathGlyphConstruction offset") if off.zero?
              con = base + off
              require_range(data, con, 4, tag)
              assembly_off = RawBytes.u16(data, con, tag)
              variant_count = RawBytes.u16(data, con + 2, tag)
              require_range(data, con, 4 + (variant_count * 4), tag)
              variant_count.times do |v|
                gid = RawBytes.u16(data, con + 4 + (v * 4), tag)
                RawBytes.fail!(tag, "variant glyph #{gid} >= numGlyphs") if gid >= num_glyphs
              end
              next if assembly_off.zero?

              asm = con + assembly_off
              require_range(data, asm, 6, tag)
              part_count = RawBytes.u16(data, asm + 4, tag)
              require_range(data, asm, 6 + (part_count * 10), tag)
              part_count.times do |p|
                gid = RawBytes.u16(data, asm + 6 + (p * 10), tag)
                RawBytes.fail!(tag, "assembly part glyph #{gid} >= numGlyphs") if gid >= num_glyphs
              end
            end
          end
        end
      end
    end
  end
end
