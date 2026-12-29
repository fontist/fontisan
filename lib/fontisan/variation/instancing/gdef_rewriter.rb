# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Resolves GDEF ItemVariationStore references for static instancing:
      # evaluates variation-indexed LigCaretList carets at the location and
      # rebuilds the table without the ItemVariationStore (v1.3 -> v1.2/v1.0).
      class GdefRewriter
        include BinaryHelpers

        # @param data [String] raw GDEF table
        # @param norm [Array<Float>] normalized coordinates (fvar order)
        def initialize(data, norm)
          @data = data
          @norm = norm
        end

        # @return [ItemVariationStore, nil] the GDEF ItemVariationStore
        def variation_store
          return nil unless @data && @data.bytesize >= 18
          return nil if u32(@data, 0) < 0x00010003

          offset = u32(@data, 14)
          return nil if offset.zero? || offset >= @data.bytesize

          ItemVariationStore.read(@data, offset)
        rescue CorruptedTableError
          nil
        end

        # Rebuild the GDEF table without its ItemVariationStore.
        #
        # @param store [ItemVariationStore, nil] store used to resolve carets
        # @return [String, nil] new GDEF bytes, or nil when nothing remains
        def rewrite(store = variation_store)
          return @data unless @data
          return @data if u32(@data, 0) < 0x00010003

          blobs = {
            4 => class_def_blob(u16(@data, 4)),
            6 => attach_list_blob(u16(@data, 6)),
            8 => lig_caret_blob(u16(@data, 8), store),
            10 => class_def_blob(u16(@data, 10)),
            12 => mark_glyph_sets_blob(u16(@data, 12)),
          }
          blobs.delete_if { |_field, blob| blob.nil? }
          return nil if blobs.empty?

          build_gdef(blobs)
        end

        private

        def class_def_blob(offset)
          return nil if offset.zero?

          bytes(@data, offset, class_def_length(@data, offset))
        end

        def attach_list_blob(offset)
          return nil if offset.zero?

          coverage_offset = u16(@data, offset)
          glyph_count = u16(@data, offset + 2)
          max_end = 4 + (glyph_count * 2)
          unless coverage_offset.zero?
            coverage_size = coverage_length(@data, offset + coverage_offset)
            max_end = [max_end, coverage_offset + coverage_size].max
          end
          glyph_count.times do |i|
            point_offset = u16(@data, offset + 4 + (i * 2))
            next if point_offset.zero?

            count = u16(@data, offset + point_offset)
            max_end = [max_end, point_offset + 2 + (count * 2)].max
          end
          bytes(@data, offset, max_end)
        end

        def mark_glyph_sets_blob(offset)
          return nil if offset.zero?

          format = u16(@data, offset)
          raise CorruptedTableError, "Unsupported MarkGlyphSets format #{format}" unless format == 1

          count = u16(@data, offset + 2)
          max_end = 4 + (count * 4)
          count.times do |i|
            coverage_offset = u32(@data, offset + 4 + (i * 4))
            next if coverage_offset.zero?

            coverage_size = coverage_length(@data, offset + coverage_offset)
            max_end = [max_end, coverage_offset + coverage_size].max
          end
          bytes(@data, offset, max_end)
        end

        def lig_caret_blob(offset, store)
          return nil if offset.zero?

          coverage_offset = u16(@data, offset)
          ligature_count = u16(@data, offset + 2)
          coverage = if coverage_offset.zero?
                       nil
                     else
                       bytes(@data, offset + coverage_offset,
                             coverage_length(@data, offset + coverage_offset))
                     end
          ligatures = Array.new(ligature_count) do |i|
            lig_offset = u16(@data, offset + 4 + (i * 2))
            lig_glyph_blob(offset + lig_offset, store)
          end
          header_size = 4 + (ligature_count * 2)
          cov_pos = coverage ? header_size : 0
          pos = header_size + (coverage ? coverage.bytesize : 0)
          offsets = ligatures.map do |blob|
            current = pos
            pos += blob.bytesize
            raise CorruptedTableError, "LigCaretList offset overflow" if current > 0xFFFF

            current
          end
          out = +"".b
          out << p16(cov_pos) << p16(ligature_count)
          offsets.each { |o| out << p16(o) }
          out << coverage if coverage
          ligatures.each { |blob| out << blob }
          out
        end

        def lig_glyph_blob(offset, store)
          caret_count = u16(@data, offset)
          carets = Array.new(caret_count) do |i|
            caret_offset = u16(@data, offset + 2 + (i * 2))
            caret_blob(offset + caret_offset, store)
          end
          pos = 2 + (caret_count * 2)
          offsets = carets.map do |blob|
            current = pos
            pos += blob.bytesize
            raise CorruptedTableError, "LigGlyph offset overflow" if current > 0xFFFF

            current
          end
          out = +"".b
          out << p16(caret_count)
          offsets.each { |o| out << p16(o) }
          carets.each { |blob| out << blob }
          out
        end

        def caret_blob(offset, store)
          format = u16(@data, offset)
          case format
          when 1
            bytes(@data, offset, 4)
          when 2
            bytes(@data, offset, 6)
          when 3
            resolve_caret_format3(offset, store)
          else
            raise CorruptedTableError, "Unsupported CaretValue format #{format}"
          end
        end

        def resolve_caret_format3(offset, store)
          coord = i16(@data, offset + 2)
          device_offset = u16(@data, offset + 4)
          device = device_offset.zero? ? nil : read_device(offset + device_offset)
          if device_offset.zero?
            return p16(1) + [coord].pack("s>")
          end

          if variation_index?(device)
            delta = store ? ot_round(store.delta(u16(device, 0), u16(device, 2), @norm)) : 0
            return p16(1) + [clamp_i16(coord + delta)].pack("s>")
          end

          # A static Device table stays a Format 3 caret with the device
          # appended immediately after the 6-byte caret header.
          p16(3) + [coord].pack("s>") + p16(6) + device
        end

        def read_device(offset)
          start_size = u16(@data, offset)
          end_size = u16(@data, offset + 2)
          format = u16(@data, offset + 4)
          return bytes(@data, offset, 6) if format == 0x8000

          unless [1, 2, 3].include?(format)
            raise CorruptedTableError, "Unsupported Device format #{format}"
          end
          raise CorruptedTableError, "Invalid Device range" if end_size < start_size

          count = end_size - start_size + 1
          bits = { 1 => 2, 2 => 4, 3 => 8 }.fetch(format)
          length = 6 + ((((count * bits) + 15) / 16) * 2)
          bytes(@data, offset, length)
        end

        def variation_index?(device)
          device && device.bytesize >= 6 && device[4, 2].unpack1("n") == 0x8000
        end

        def build_gdef(blobs)
          minor = blobs.key?(12) ? 2 : 0
          header_size = minor.zero? ? 12 : 14
          pos = header_size
          fields = {}
          body = +"".b
          [4, 6, 8, 10, 12].each do |field|
            blob = blobs[field]
            next unless blob

            raise CorruptedTableError, "GDEF offset overflow" if pos > 0xFFFF

            fields[field] = pos
            body << blob
            pos += blob.bytesize
          end
          out = +"".b
          out << [1, minor].pack("nn")
          [4, 6, 8, 10].each { |field| out << p16(fields.fetch(field, 0)) }
          out << p16(fields.fetch(12, 0)) unless minor.zero?
          out << body
          out
        end
      end
    end
  end
end
