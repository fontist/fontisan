# frozen_string_literal: true

module Fontisan
  module Face
    # The OpenType features a font offers (its GSUB and GPOS feature lists) and
    # the names it gives its stylistic sets (`ss01`..`ss20`), for a Typography
    # panel to show only what the selected fonts can do.
    #
    # Mirrors DesignCraft `crates/fonts/src/features.rs` and fontisan-rs
    # `sfnt::features` (commit f141dd47 / #81).
    module Features
      # What one font's layout tables offer.
      Info = Struct.new(:tags, :stylistic_sets, keyword_init: true)

      module_function

      # The features +font+ offers (GSUB and GPOS FeatureLists); a face without
      # layout tables offers none.
      #
      # @param font [Fontisan::SfntFont]
      # @return [Info]
      def read(font)
        tags = {}
        stylistic_sets = {}
        name = NameTable.table(font)
        ["GSUB", "GPOS"].each do |tag|
          collect(font, tag, name, tags, stylistic_sets)
        end
        Info.new(tags: tags.keys.sort, stylistic_sets: stylistic_sets.sort.to_h)
      end

      # @api private
      def collect(font, tag, name, tags, stylistic_sets)
        raw = raw_table(font, tag)
        return unless raw && raw.bytesize >= 10

        feature_list_offset = u16(raw, 6)
        return if feature_list_offset.nil? || feature_list_offset.zero? || feature_list_offset >= raw.bytesize

        list = raw.byteslice(feature_list_offset..)
        return unless list

        count = u16(list, 0)
        return if count.nil?

        count.times do |i|
          record = list.byteslice(2 + (i * 6), 6)
          break if record.nil? || record.bytesize < 6

          feature_tag = record.byteslice(0, 4).dup.force_encoding("UTF-8").scrub
          offset = u16(record, 4)
          next if offset.nil?

          set = set_number(feature_tag)
          if set && !stylistic_sets.key?(set)
            name_id = stylistic_set_name_id(list, offset)
            if name_id
              value = NameTable.english_or_first(name, name_id)
              stylistic_sets[set] = value if value && !value.empty?
            end
          end
          tags[feature_tag] = true
        end
      end

      # The stylistic set number of an `ssNN` tag (1..20), or nil.
      def set_number(tag)
        return nil unless tag.start_with?("ss")

        tail = tag[2..]
        return nil if tail.nil? || tail.empty? || tail.match?(/\s/)

        number = tail.match?(/\A\+?\d+\z/) ? tail.to_i : nil
        number if number && (1..20).cover?(number)
      end

      # The `uiNameID` of a stylistic set FeatureParams table: version u16,
      # then uiNameID u16. nil when the feature has no parameters or they do
      # not fit.
      def stylistic_set_name_id(list, offset)
        feature = list.byteslice(offset..)
        return nil if feature.nil? || feature.bytesize < 4

        params_offset = u16(feature, 0)
        return nil if params_offset.nil? || params_offset.zero?

        params = feature.byteslice(params_offset, 4)
        return nil if params.nil? || params.bytesize < 4

        params.byteslice(2, 2).unpack1("n")
      end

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
        return nil if offset.nil? || offset + 2 > data.bytesize

        data.byteslice(offset, 2).unpack1("n")
      end
    end
  end
end
