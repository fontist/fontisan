# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Applies MVAR (Metrics Variations) deltas at a normalized location to the
      # font-wide metrics tables (OS/2, hhea, vhea, post).
      class MvarApplier
        include BinaryHelpers

        # tag => [table, byte offset, signedness, minimum OS/2 version]
        ENTRIES = {
          "hasc" => ["OS/2", 68, :i16, 0],
          "hdsc" => ["OS/2", 70, :i16, 0],
          "hlgp" => ["OS/2", 72, :i16, 0],
          "hcla" => ["OS/2", 74, :u16, 0],
          "hcld" => ["OS/2", 76, :u16, 0],
          "vasc" => ["vhea", 4, :i16, 0],
          "vdsc" => ["vhea", 6, :i16, 0],
          "vlgp" => ["vhea", 8, :i16, 0],
          "hcrs" => ["hhea", 18, :i16, 0],
          "hcrn" => ["hhea", 20, :i16, 0],
          "hcof" => ["hhea", 22, :i16, 0],
          "vcrs" => ["vhea", 18, :i16, 0],
          "vcrn" => ["vhea", 20, :i16, 0],
          "vcof" => ["vhea", 22, :i16, 0],
          "xhgt" => ["OS/2", 86, :i16, 2],
          "cpht" => ["OS/2", 88, :i16, 2],
          "sbxs" => ["OS/2", 10, :i16, 0],
          "sbys" => ["OS/2", 12, :i16, 0],
          "sbxo" => ["OS/2", 14, :i16, 0],
          "sbyo" => ["OS/2", 16, :i16, 0],
          "spxs" => ["OS/2", 18, :i16, 0],
          "spys" => ["OS/2", 20, :i16, 0],
          "spxo" => ["OS/2", 22, :i16, 0],
          "spyo" => ["OS/2", 24, :i16, 0],
          "strs" => ["OS/2", 26, :i16, 0],
          "stro" => ["OS/2", 28, :i16, 0],
          "unds" => ["post", 10, :i16, 0],
          "undo" => ["post", 8, :i16, 0],
        }.freeze

        # @param data [String, nil] raw MVAR table
        def initialize(data)
          @data = data
          @mutated = []
        end

        # Apply the MVAR deltas to +tables+ in place (copy-on-write per table).
        #
        # @param tables [Hash{String=>String}] table tags to raw bytes
        # @param norm [Array<Float>] normalized coordinates (fvar order)
        def apply(tables, norm)
          return unless @data && @data.bytesize >= 12

          store = variation_store
          return unless store

          synced = vertical_metrics_synced?(tables)
          original_typo = os2_typo_metrics(tables["OS/2"])
          apply_records(tables, store, norm)
          sync_vertical_metrics(tables, synced) if original_typo
        end

        private

        def variation_store
          offset = u16(@data, 10)
          return nil if offset.zero? || offset >= @data.bytesize

          ItemVariationStore.read(@data, offset)
        rescue CorruptedTableError
          nil
        end

        def apply_records(tables, store, norm)
          _major, _minor, _reserved, record_size, record_count = @data[0, 10].unpack("nnnnn")
          pos = 12
          record_count.times do
            break if pos + 8 > @data.bytesize

            tag = @data[pos, 4]
            outer, inner = @data[pos + 4, 4].unpack("nn")
            apply_record(tables, store, norm, tag, outer, inner)
            pos += record_size
          end
        end

        def apply_record(tables, store, norm, tag, outer, inner)
          target = ENTRIES[tag]
          return unless target

          table_tag, offset, kind, min_version = target
          table = writable_table(tables, table_tag)
          return unless writable_field?(table, table_tag, offset, min_version)

          delta = ot_round(store.delta(outer, inner, norm))
          return if delta.zero?

          current = kind == :u16 ? u16(table, offset) : i16(table, offset)
          updated = kind == :u16 ? clamp_u16(current + delta) : clamp_i16(current + delta)
          table[offset, 2] = [updated].pack(kind == :u16 ? "n" : "s>")
        end

        def writable_table(tables, tag)
          return nil unless tables[tag]
          return tables[tag] if @mutated.include?(tag)

          @mutated << tag
          tables[tag] = tables[tag].dup
        end

        def writable_field?(table, tag, offset, min_version)
          return false unless table && offset + 2 <= table.bytesize

          os2_too_old = tag == "OS/2" && min_version.positive? &&
            (table.bytesize < 4 || u16(table, 0) < min_version)
          return false if os2_too_old

          true
        end

        def vertical_metrics_synced?(tables)
          os2 = tables["OS/2"]
          hhea = tables["hhea"]
          return false unless os2 && hhea
          return false if os2.bytesize < 74 || hhea.bytesize < 10

          os2[68, 6].unpack("s>3") == hhea[4, 6].unpack("s>3")
        end

        def os2_typo_metrics(table)
          return nil unless table && table.bytesize >= 74

          table[68, 6].unpack("s>3")
        end

        def sync_vertical_metrics(tables, synced)
          return unless synced

          os2 = tables["OS/2"]
          return unless os2 && os2.bytesize >= 74

          new_metrics = os2[68, 6].unpack("s>3")
          hhea = writable_table(tables, "hhea")
          return unless hhea && hhea.bytesize >= 10

          hhea[4, 6] = new_metrics.pack("s>3")
        end
      end
    end
  end
end
