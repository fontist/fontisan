# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # Post strategy: version 2 glyph names are re-encoded for the subset's
      # glyph order (and version 1 is converted to version 2); the
      # `drop_names` option (and layout-aware web subsetting) rewrites the
      # table as version 3 with no glyph names.
      class Post
        TAG = "post"
        VERSION_1 = 0x00010000
        VERSION_2 = 0x00020000
        VERSION_25 = 0x00025000
        VERSION_3 = 0x00030000
        VERSION_4 = 0x00040000

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          _ = table
          raw = context.font.table_data["post"]
          RawBytes.fail!(TAG, "table data is missing") if raw.nil? || raw.empty?
          RawBytes.fail!(TAG, "table too short") if raw.bytesize < 32

          return build_v3(raw) if context.options.drop_names || Layout.enabled?(context.options)

          version = RawBytes.u32(raw, 0, TAG)
          case version
          when VERSION_3 then raw.dup
          when VERSION_2 then rebuild_v2(context, raw)
          when VERSION_1 then rebuild_from_v1(context, raw)
          when VERSION_25
            RawBytes.fail!(TAG, "version 2.5 is not supported")
          when VERSION_4
            RawBytes.fail!(TAG, "version 4.0 is not supported")
          else
            RawBytes.fail!(TAG, "unsupported version 0x#{version.to_s(16)}")
          end
        end

        # Parse version 2 name storage: header(32) + numGlyphs + indices +
        # Pascal strings. Public so the output validator can reuse it.
        def self.parse_v2_table(raw, tag: TAG)
          RawBytes.fail!(tag, "table too short") if raw.bytesize < 34
          count = RawBytes.u16(raw, 32, tag)
          need = 34 + (count * 2)
          RawBytes.fail!(tag, "glyph name index runs past table") if need > raw.bytesize
          indices = raw.byteslice(34, count * 2).unpack("n*")
          custom = []
          pos = need
          while pos < raw.bytesize
            length = raw.getbyte(pos)
            if length.zero?
              rest = raw.byteslice(pos, raw.bytesize - pos)
              break if rest.bytes.all?(&:zero?)

              custom << "".b
              pos += 1
              next
            end
            if pos + 1 + length > raw.bytesize
              RawBytes.fail!(tag, "Pascal string runs past table")
            end
            custom << raw.byteslice(pos + 1, length)
            pos += 1 + length
          end
          { count: count, indices: indices, custom_names: custom }
        end

        class << self
          private

          def build_v3(raw)
            data = String.new(encoding: Encoding::BINARY)
            data << [VERSION_3].pack("N")
            data << if raw&.length && raw.length >= 32
                      raw.byteslice(4, 28)
                    else
                      [0, 0, 0, 0, 0, 0, 0].pack("N7")
                    end
            data
          end

          def rebuild_from_v1(context, raw)
            count = RawBytes.num_glyphs(context.font)
            if count > 258
              RawBytes.fail!(TAG, "version 1 table cannot describe #{count} glyphs")
            end
            names = Array.new(count) { |gid| Tables::Post::STANDARD_NAMES[gid] || ".notdef" }
            build_v2(context, raw, names)
          end

          def rebuild_v2(context, raw)
            parsed = parse_v2_table(raw)
            count = RawBytes.num_glyphs(context.font)
            if parsed[:indices].size < count
              RawBytes.fail!(TAG, "post has #{parsed[:indices].size} names, maxp has #{count} glyphs")
            end
            names = Array.new(count) do |gid|
              name_for_index(parsed, gid)
            end
            build_v2(context, raw, names)
          end

          def name_for_index(parsed, gid)
            index = parsed[:indices][gid]
            RawBytes.fail!(TAG, "glyph #{gid} has no name index") if index.nil?
            if index < 258
              Tables::Post::STANDARD_NAMES[index] || ".notdef"
            else
              name = parsed[:custom_names][index - 258]
              RawBytes.fail!(TAG, "glyph #{gid} references missing custom name #{index}") if name.nil?
              name
            end
          end

          def build_v2(context, raw, source_names)
            mapping = context.mapping
            standard_index = standard_name_index
            custom_index = {}
            custom_names = []
            indices = Array.new(mapping.size) do |new_gid|
              old_gid = mapping.old_id(new_gid)
              name = if old_gid.nil?
                       ".notdef"
                     else
                       source_names[old_gid] ||
                         RawBytes.fail!(TAG, "glyph #{old_gid} has no name")
                     end
              name = name.to_s.b
              if name.bytesize > 255
                RawBytes.fail!(TAG, "glyph name too long (#{name.bytesize} bytes)")
              end

              if (std = standard_index[name])
                std
              elsif (existing = custom_index[name])
                existing
              else
                index = 258 + custom_names.size
                custom_index[name] = index
                custom_names << name
                index
              end
            end

            header = raw.byteslice(0, 32).dup
            header[0, 4] = [VERSION_2].pack("N")
            out = String.new(encoding: Encoding::BINARY)
            out << header
            RawBytes.p16(out, mapping.size, TAG)
            indices.each { |index| RawBytes.p16(out, index, TAG) }
            custom_names.each do |name|
              out << [name.bytesize].pack("C")
              out << name
            end
            out
          end

          def standard_name_index
            @standard_name_index ||= Tables::Post::STANDARD_NAMES
              .each_with_index.to_h { |name, index| [name.b, index] }.freeze
          end
        end
      end
    end
  end
end
