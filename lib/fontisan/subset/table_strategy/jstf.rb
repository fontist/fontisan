# frozen_string_literal: true

module Fontisan
  module Subset
    module TableStrategy
      # JSTF (Justification) strategy.
      #
      # JSTF is rebuilt from its parsed structures:
      #   - ExtenderGlyph lists are filtered/remapped.
      #   - JstfMax lookup tables are subset through the GPOS layout
      #     subsetter (Layout.subset_lookup).
      #   - JstfGSUBModList / JstfGPOSModList hold lookup indices into the
      #     GSUB/GPOS lookup lists, which are compacted and renumbered by
      #     the layout subsetter. Those lists cannot be remapped safely
      #     here, so they are dropped (their offsets become NULL), which
      #     is valid JSTF and only prunes optional justification behaviour.
      #   - Priorities / LangSys / Scripts that end up empty are pruned.
      #
      # The structure is rebuilt with freshly computed offsets so no stale
      # glyph ID or lookup index survives.
      class Jstf
        TAG = "JSTF"
        PRIORITY_OFFSETS = 10
        SHRINK_MAX_INDEX = 4
        EXTENSION_MAX_INDEX = 9

        def self.call(context:, tag: "_", table: nil)
          _ = tag
          data = RawBytes.fetch(context, TAG, table)
          parsed = parse(data, TAG)
          mapping = context.mapping

          scripts = parsed[:scripts].filter_map do |script|
            bytes = subset_script(script, mapping)
            { tag: script[:tag], bytes: bytes } if bytes
          end
          return nil if scripts.empty?

          header_size = 6 + (scripts.size * 6)
          offsets = []
          pos = header_size
          scripts.each do |script|
            offsets << pos
            pos += script[:bytes].bytesize
          end

          out = String.new(encoding: Encoding::BINARY)
          out << [parsed[:major], parsed[:minor], scripts.size].pack("nnn")
          scripts.each_with_index do |script, i|
            out << script[:tag]
            RawBytes.p16(out, offsets[i], TAG)
          end
          scripts.each { |script| out << script[:bytes] }
          out
        end

        def self.validate(data, num_glyphs:, tag: TAG, lookup_validator: nil)
          parsed = parse(data, tag, lookup_validator: lookup_validator)
          parsed[:scripts].each do |script|
            prev = nil
            script[:extender_glyphs].each do |gid|
              RawBytes.fail!(tag, "extender glyph #{gid} >= numGlyphs") if gid >= num_glyphs
              RawBytes.fail!(tag, "extender glyphs not sorted") if prev && gid <= prev

              prev = gid
            end
          end
        end

        class << self
          private

          # ---------- parsing ----------

          def parse(data, tag, lookup_validator: nil)
            RawBytes.fail!(tag, "table too short") if data.bytesize < 6
            major = RawBytes.u16(data, 0, tag)
            minor = RawBytes.u16(data, 2, tag)
            RawBytes.fail!(tag, "unsupported JSTF version #{major}.#{minor}") unless major == 1 && minor.zero?

            count = RawBytes.u16(data, 4, tag)
            require_bytes(data, 6, count * 6, tag)
            scripts = Array.new(count) do |i|
              rec = 6 + (i * 6)
              tag_bytes = data.byteslice(rec, 4)
              offset = RawBytes.u16(data, rec + 4, tag)
              parse_script(data, offset, tag_bytes, tag,
                           lookup_validator: lookup_validator)
            end
            { major: major, minor: minor, scripts: scripts }
          end

          def parse_script(data, abs, script_tag, tag, lookup_validator:)
            require_bytes(data, abs, 6, tag)
            extender_off = RawBytes.u16(data, abs, tag)
            default_off = RawBytes.u16(data, abs + 2, tag)
            count = RawBytes.u16(data, abs + 4, tag)
            require_bytes(data, abs, 6 + (count * 6), tag)

            extender_glyphs = if extender_off.positive?
                                parse_extender(data, abs + extender_off, tag)
                              else
                                []
                              end
            default_lang = if default_off.positive?
                             parse_langsys(data, abs + default_off, tag,
                                           lookup_validator: lookup_validator)
                           end
            lang_systems = Array.new(count) do |i|
              rec = abs + 6 + (i * 6)
              lang_tag = data.byteslice(rec, 4)
              off = RawBytes.u16(data, rec + 4, tag)
              RawBytes.fail!(tag, "null JstfLangSys offset") if off.zero?
              { tag: lang_tag,
                lang: parse_langsys(data, abs + off, tag,
                                    lookup_validator: lookup_validator) }
            end
            { tag: script_tag, extender_glyphs: extender_glyphs,
              default_lang: default_lang, lang_systems: lang_systems }
          end

          def parse_extender(data, abs, tag)
            require_bytes(data, abs, 2, tag)
            count = RawBytes.u16(data, abs, tag)
            require_bytes(data, abs, 2 + (count * 2), tag)
            Array.new(count) { |i| RawBytes.u16(data, abs + 2 + (i * 2), tag) }
          end

          def parse_langsys(data, abs, tag, lookup_validator:)
            require_bytes(data, abs, 2, tag)
            count = RawBytes.u16(data, abs, tag)
            require_bytes(data, abs, 2 + (count * 2), tag)
            priorities = Array.new(count) do |i|
              off = RawBytes.u16(data, abs + 2 + (i * 2), tag)
              RawBytes.fail!(tag, "null JstfPriority offset") if off.zero?
              parse_priority(data, abs + off, tag, lookup_validator: lookup_validator)
            end
            { priorities: priorities }
          end

          def parse_priority(data, abs, tag, lookup_validator:)
            require_bytes(data, abs, PRIORITY_OFFSETS * 2, tag)
            offsets = Array.new(PRIORITY_OFFSETS) do |i|
              RawBytes.u16(data, abs + (i * 2), tag)
            end
            jstf_max = {}
            offsets.each_with_index do |off, index|
              next if off.zero?

              target = abs + off
              if [SHRINK_MAX_INDEX, EXTENSION_MAX_INDEX].include?(index)
                jstf_max[index] = parse_jstf_max(data, target, tag,
                                                 lookup_validator: lookup_validator)
              else
                parse_mod_list(data, target, tag)
              end
            end
            { jstf_max: jstf_max }
          end

          def parse_mod_list(data, abs, tag)
            require_bytes(data, abs, 2, tag)
            count = RawBytes.u16(data, abs, tag)
            require_bytes(data, abs, 2 + (count * 2), tag)
          end

          def parse_jstf_max(data, abs, tag, lookup_validator:)
            require_bytes(data, abs, 2, tag)
            count = RawBytes.u16(data, abs, tag)
            require_bytes(data, abs, 2 + (count * 2), tag)
            lookups = Array.new(count) do |i|
              off = RawBytes.u16(data, abs + 2 + (i * 2), tag)
              RawBytes.fail!(tag, "null JstfMax lookup offset") if off.zero?
              lookup_abs = abs + off
              require_bytes(data, lookup_abs, 6, tag)
              slice = data.byteslice(lookup_abs, data.bytesize - lookup_abs)
              lookup_validator&.call(slice)
              slice
            end
            { lookups: lookups }
          end

          # ---------- subsetting ----------

          def subset_script(script, mapping)
            extender = script[:extender_glyphs].filter_map { |g| mapping.new_id(g) }.uniq.sort
            default_lang = subset_langsys(script[:default_lang], mapping)
            lang_systems = script[:lang_systems].filter_map do |rec|
              bytes = subset_langsys(rec[:lang], mapping)
              { tag: rec[:tag], bytes: bytes } if bytes
            end
            return nil if extender.empty? && default_lang.nil? && lang_systems.empty?

            header_size = 6 + (lang_systems.size * 6)
            pos = header_size
            extender_bytes = nil
            extender_off = 0
            unless extender.empty?
              extender_bytes = [extender.size].pack("n") + extender.pack("n*")
              extender_off = pos
              pos += extender_bytes.bytesize
            end
            default_off = 0
            if default_lang
              default_off = pos
              pos += default_lang.bytesize
            end
            lang_offsets = []
            lang_systems.each do |rec|
              lang_offsets << pos
              pos += rec[:bytes].bytesize
            end

            out = String.new(encoding: Encoding::BINARY)
            out << [extender_off, default_off, lang_systems.size].pack("nnn")
            lang_systems.each_with_index do |rec, i|
              out << rec[:tag]
              RawBytes.p16(out, lang_offsets[i], TAG)
            end
            out << extender_bytes if extender_bytes
            out << default_lang if default_lang
            lang_systems.each { |rec| out << rec[:bytes] }
            out
          end

          def subset_langsys(lang, mapping)
            return nil unless lang

            priorities = lang[:priorities].filter_map { |prio| subset_priority(prio, mapping) }
            return nil if priorities.empty?

            header_size = 2 + (priorities.size * 2)
            offsets = []
            pos = header_size
            priorities.each do |bytes|
              offsets << pos
              pos += bytes.bytesize
            end
            out = String.new(encoding: Encoding::BINARY)
            RawBytes.p16(out, priorities.size, TAG)
            offsets.each { |off| RawBytes.p16(out, off, TAG) }
            priorities.each { |bytes| out << bytes }
            out
          end

          def subset_priority(prio, mapping)
            shrink = prio[:jstf_max][SHRINK_MAX_INDEX]
            extension = prio[:jstf_max][EXTENSION_MAX_INDEX]
            shrink_bytes = subset_jstf_max(shrink, mapping)
            extension_bytes = subset_jstf_max(extension, mapping)
            return nil if shrink_bytes.nil? && extension_bytes.nil?

            header_size = PRIORITY_OFFSETS * 2
            offsets = Array.new(PRIORITY_OFFSETS, 0)
            pos = header_size
            if shrink_bytes
              offsets[SHRINK_MAX_INDEX] = pos
              pos += shrink_bytes.bytesize
            end
            if extension_bytes
              offsets[EXTENSION_MAX_INDEX] = pos
              pos + extension_bytes.bytesize
            end
            out = String.new(encoding: Encoding::BINARY)
            offsets.each { |off| RawBytes.p16(out, off, TAG) }
            out << shrink_bytes if shrink_bytes
            out << extension_bytes if extension_bytes
            out
          end

          def subset_jstf_max(jstf_max, mapping)
            return nil unless jstf_max

            lookups = jstf_max[:lookups].filter_map do |slice|
              Layout.subset_lookup(slice, mapping, true, {})
            end
            return nil if lookups.empty?

            header_size = 2 + (lookups.size * 2)
            offsets = []
            pos = header_size
            lookups.each do |bytes|
              offsets << pos
              pos += bytes.bytesize
            end
            out = String.new(encoding: Encoding::BINARY)
            RawBytes.p16(out, lookups.size, TAG)
            offsets.each { |off| RawBytes.p16(out, off, TAG) }
            lookups.each { |bytes| out << bytes }
            out
          end

          def require_bytes(data, abs, len, tag)
            if abs.negative? || len.negative? || abs + len > data.bytesize
              RawBytes.fail!(tag, "range [#{abs}, #{abs + len}) outside table")
            end
          end
        end
      end
    end
  end
end
