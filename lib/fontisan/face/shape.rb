# frozen_string_literal: true

module Fontisan
  module Face
    # Which script, language system, features and lookup order the GSUB or
    # GPOS table resolves to for a shaping request: the `ShapeTableInfo` of
    # fontisan-rs's glyph-run shaper (`sfnt::shape::resolve_layout`).
    #
    # The full bidi/script/glyph-run text layer lives in fontisan-rs; this
    # module mirrors only the layout resolution facts so the Ruby tier can
    # report the same script/language/features/lookups.
    module Shape
      # The default feature tags, in the order resolved (HarfBuzz's LTR set).
      DEFAULT_FEATURES = %w[
        rvrn ltra ltrm ccmp locl rlig calt clig curs dist kern liga rclt mark mkmk
      ].freeze

      # A table's resolved script, language system, features and lookups.
      Info = Struct.new(:script, :language, :features, :lookups, keyword_init: true)

      module_function

      # Resolve +table+ ("GSUB" or "GPOS") for the requested shaping options.
      #
      # @param font [Fontisan::SfntFont]
      # @param table [String] "GSUB" or "GPOS"
      # @param script [String, nil] requested OpenType script tag
      # @param language [String, nil] requested language system tag
      # @param features [Array<String, Array, Hash>] user feature settings
      #   ("liga", "-kern", ["kern", false], { tag: "liga", enabled: true })
      # @param vertical [Boolean] enable vertical shaping (`vert`)
      # @param variations [Array<Float>, nil] normalized variation coordinates
      #   in fvar order (`[-1, 1]`)
      # @return [Info]
      def table_info(font, table: "GSUB", script: nil, language: nil, features: [], vertical: false, variations: nil)
        raw = raw_table(font, table)
        return empty_info unless raw

        layout = parse_layout(raw)
        return empty_info unless layout

        settings = normalize_features(features)
        coords = normalize_variations(variations)
        resolve(layout, script, language, settings, vertical, coords, table == "GSUB")
      end

      # @api private
      def empty_info
        Info.new(script: nil, language: nil, features: [], lookups: [])
      end

      # @api private
      def resolve(layout, script, language, settings, vertical, coords, gsub)
        info = empty_info
        data = layout[:data]
        return info unless layout[:script_list]

        script_list = data.byteslice(layout[:script_list_offset]..)
        return info unless script_list

        selected = select_script(script_list, tag_bytes(script))
        return info unless selected

        script_tag, script_offset = selected
        info.script = script_tag.dup.force_encoding("UTF-8").scrub
        script_bytes = script_list.byteslice(script_offset..)
        return info unless script_bytes

        default_lang_off = u16(script_bytes, 0) || 0
        lang_count = u16(script_bytes, 2) || 0
        lang_off = default_lang_off.zero? ? nil : default_lang_off
        chosen_language = nil
        want_lang = tag_bytes(language)
        if want_lang
          run = slice_safe(script_bytes, 4, lang_count * 6) || "".b
          run.bytes.each_slice(6) do |rec|
            tag = rec[0, 4].pack("C*")
            next unless tag == want_lang

            lang_off = (rec[4] << 8) | rec[5]
            chosen_language = want_lang
            break
          end
        end
        info.language = if chosen_language
                          chosen_language.dup.force_encoding("UTF-8").scrub
                        end
        return info if lang_off.nil?

        lang_sys = script_bytes.byteslice(lang_off..)
        return info unless lang_sys

        required_index = u16(lang_sys, 2) || 0xFFFF
        feature_count = u16(lang_sys, 4) || 0
        feature_indices_bytes = slice_safe(lang_sys, 6, feature_count * 2)
        return info unless feature_indices_bytes

        feature_list = layout[:feature_list]
        return info unless feature_list

        feature_records = read_feature_records(feature_list)
        return info unless feature_records

        lookup_count = layout[:lookup_count]

        feature_lookups = lambda do |index|
          rec = feature_records[index]
          next [] unless rec

          table_bytes = feature_list.byteslice(rec[:offset]..)
          next [] unless table_bytes

          default_lookups = read_feature_lookups(table_bytes) || []
          varied = varied_feature_lookups(layout, index, coords)
          (varied || default_lookups).select { |l| l < lookup_count }
        end

        user_setting = lambda do |tag|
          settings.reverse.find { |t, _| t == tag }&.last
        end

        rvrn_lookups = []
        lookups = []
        seen_tags = []

        if required_index != 0xFFFF
          rec = feature_records[required_index]
          if rec
            tag = rec[:tag]
            unless seen_tags.include?(tag)
              seen_tags << tag
              info.features << tag
              if tag == "rvrn".b
                rvrn_lookups.concat(feature_lookups.call(required_index))
              else
                lookups.concat(feature_lookups.call(required_index))
              end
            end
          end
        end

        feature_indices_bytes.bytes.each_slice(2) do |bytes|
          next unless bytes.length == 2

          index = (bytes[0] << 8) | bytes[1]
          rec = feature_records[index]
          next unless rec

          tag = rec[:tag]
          next if seen_tags.include?(tag)

          seen_tags << tag
          enabled = user_setting.call(tag)
          enabled = DEFAULT_FEATURES.include?(tag.dup.force_encoding("UTF-8")) if enabled.nil?
          next unless enabled

          info.features << tag
          if tag == "rvrn".b
            rvrn_lookups.concat(feature_lookups.call(index))
          else
            lookups.concat(feature_lookups.call(index))
          end
        end

        if vertical && !seen_tags.include?("vert".b)
          vert_enabled = user_setting.call("vert".b)
          vert_enabled = true if vert_enabled.nil?
          if vert_enabled
            index = feature_records.index { |r| r[:tag] == "vert".b }
            if index
              seen_tags << "vert".b
              info.features << "vert".b
              lookups.concat(feature_lookups.call(index))
            end
          end
        end

        lookups = lookups.sort.uniq
        rvrn_lookups = rvrn_lookups.sort.uniq
        info.lookups = if gsub
                         rvrn_lookups + lookups
                       else
                         (lookups + rvrn_lookups).sort.uniq
                       end
        info.features = info.features.map { |t| t.dup.force_encoding("UTF-8").scrub }
        info
      end

      # @api private
      def parse_layout(data)
        return nil if data.bytesize < 10

        major = u16(data, 0)
        return nil unless major == 1

        minor = u16(data, 2) || 0
        script_list_offset = u16(data, 4) || 0
        feature_list_offset = u16(data, 6) || 0
        lookup_list_offset = u16(data, 8) || 0
        feature_variations_offset =
          if minor >= 1
            data.bytesize >= 14 ? u32(data, 10) : nil
          else
            0
          end
        script_list = script_list_offset.zero? ? nil : data.byteslice(script_list_offset..)
        feature_list = feature_list_offset.zero? ? nil : data.byteslice(feature_list_offset..)
        lookup_count = 0
        unless lookup_list_offset.zero?
          list = data.byteslice(lookup_list_offset..)
          if list
            count = u16(list, 0)
            lookup_count = count if count && slice_safe(list, 2, count * 2)
          end
        end
        {
          data: data,
          minor_version: minor,
          feature_variations_offset: feature_variations_offset || 0,
          script_list_offset: script_list_offset,
          feature_list: feature_list,
          script_list: !script_list.nil?,
          lookup_count: lookup_count,
        }
      end

      # @api private
      def select_script(script_list, requested)
        count = u16(script_list, 0)
        return nil if count.nil?

        run = slice_safe(script_list, 2, count * 6)
        return nil unless run

        records = run.bytes.each_slice(6).map do |r|
          [r[0, 4].pack("C*"), (r[4] << 8) | r[5]]
        end
        candidates = []
        candidates << requested if requested
        candidates << "DFLT".b
        candidates << "dflt".b
        candidates << "latn".b
        candidates.each do |want|
          records.each do |tag, offset|
            return [tag, offset] if tag == want
          end
        end
        nil
      end

      # @api private
      def read_feature_records(feature_list)
        count = u16(feature_list, 0)
        return nil if count.nil?

        run = slice_safe(feature_list, 2, count * 6)
        return nil unless run

        run.bytes.each_slice(6).map do |r|
          { tag: r[0, 4].pack("C*"), offset: (r[4] << 8) | r[5] }
        end
      end

      # @api private
      def read_feature_lookups(feature)
        count = u16(feature, 2)
        return nil if count.nil?

        run = slice_safe(feature, 4, count * 2)
        return nil unless run

        run.bytes.each_slice(2).map { |r| (r[0] << 8) | r[1] }
      end

      # @api private
      def varied_feature_lookups(layout, feature_index, coords)
        return nil if layout[:minor_version] < 1 || layout[:feature_variations_offset].zero?

        data = layout[:data]
        fv = data.byteslice(layout[:feature_variations_offset]..)
        return nil unless fv && u16(fv, 0) == 1

        record_count = u32(fv, 4)
        return nil if record_count.nil?

        records = slice_safe(fv, 8, record_count * 8)
        return nil unless records

        records.bytes.each_slice(8) do |rec|
          cond_off = (rec[0] << 24) | (rec[1] << 16) | (rec[2] << 8) | rec[3]
          subst_off = (rec[4] << 24) | (rec[5] << 16) | (rec[6] << 8) | rec[7]
          next unless conditions_match?(fv, cond_off, coords)

          return feature_substitution(fv, subst_off, feature_index)
        end
        nil
      end

      # @api private
      def conditions_match?(font_data, offset, coords)
        return true if offset.zero?

        set = font_data.byteslice(offset..)
        return false unless set

        count = u16(set, 0)
        return false if count.nil?

        run = slice_safe(set, 2, count * 4)
        return false unless run

        run.bytes.each_slice(4) do |chunk|
          off = (chunk[0] << 24) | (chunk[1] << 16) | (chunk[2] << 8) | chunk[3]
          cond = set.byteslice(off..)
          return false unless cond && u16(cond, 0) == 1

          axis = u16(cond, 2)
          return false if axis.nil?

          min = i16(cond, 4)
          max = i16(cond, 6)
          return false if min.nil? || max.nil?

          coord = coords[axis] || 0
          return false if coord < min || coord > max
        end
        true
      end

      # @api private
      def feature_substitution(font_data, offset, feature_index)
        return nil if offset.zero?

        subst = font_data.byteslice(offset..)
        return nil unless subst && u32(subst, 0) == 0x00010000

        count = u16(subst, 4)
        return nil if count.nil?

        run = slice_safe(subst, 6, count * 6)
        return nil unless run

        run.bytes.each_slice(6) do |rec|
          index = (rec[0] << 8) | rec[1]
          next unless index == feature_index

          off = (rec[2] << 24) | (rec[3] << 16) | (rec[4] << 8) | rec[5]
          feature = subst.byteslice(off..)
          return nil unless feature

          return read_feature_lookups(feature)
        end
        nil
      end

      # @api private
      def normalize_features(features)
        Array(features).map do |setting|
          case setting
          when String
            if setting.start_with?("-")
              [tag_bytes(setting[1..]), false]
            else
              [tag_bytes(setting.delete_prefix("+")), true]
            end
          when Array
            [tag_bytes(setting[0]), setting[1] != false]
          when Hash
            tag = setting[:tag] || setting["tag"]
            enabled = setting.key?(:enabled) ? setting[:enabled] : setting.fetch("enabled", true)
            [tag_bytes(tag), enabled != false]
          else
            [tag_bytes(setting.to_s), true]
          end
        end
      end

      # @api private
      def normalize_variations(variations)
        return [] if variations.nil?

        Array(variations).map do |v|
          clamped = v.to_f.clamp(-1.0, 1.0)
          (clamped * 16_384.0).round
        end
      end

      # @api private
      def tag_bytes(tag)
        return nil if tag.nil?

        tag.to_s.b.ljust(4, " ").byteslice(0, 4)
      end

      # @api private
      def slice_safe(data, start, length)
        return nil if length.nil? || length.negative? || start + length > data.bytesize

        data.byteslice(start, length)
      end

      # @api private
      # The raw bytes of +tag+, loading it first when the font is lazy: the
      # parsed table keeps the whole table data (`raw_data`).
      def raw_table(font, tag)
        return nil unless font.has_table?(tag)

        table = font.table(tag)
        return nil unless table

        data = if table.respond_to?(:raw_data) && table.raw_data
                 table.raw_data
               else
                 font.table_data(tag)
               end
        data.nil? || data.empty? ? nil : data.b
      rescue StandardError
        nil
      end

      def u16(data, offset)
        return nil if offset.nil? || offset.negative? || offset + 2 > data.bytesize

        data.byteslice(offset, 2).unpack1("n")
      end

      def i16(data, offset)
        return nil if offset.nil? || offset.negative? || offset + 2 > data.bytesize

        value = data.byteslice(offset, 2).unpack1("n")
        value >= 0x8000 ? value - 0x10000 : value
      end

      def u32(data, offset)
        return nil if offset.nil? || offset.negative? || offset + 4 > data.bytesize

        data.byteslice(offset, 4).unpack1("N")
      end
    end
  end
end
