# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The meta table must declare ScriptLangTags for dlng and slng.
      #
      # Port of Fontspector's `googlefonts/meta/script_lang_tags` check.
      class GooglefontsMetaScriptLangTagsCheck < Check
        def self.call(font)
          data = font.has_table?("meta") ? font.table_data("meta") : nil
          return lacks_meta_table unless data && data.bytesize >= 16

          records = data_map_records(data)
          issues = []
          dlng = records.find { |tag, _off, _len| tag == "dlng" }
          if dlng
            issues.concat(dump_data_map(data, dlng))
          else
            issues << issue(
              severity: :error,
              message: "Please specify which languages and scripts this font is designed for.",
              location: "meta.dlng",
            )
          end
          slng = records.find { |tag, _off, _len| tag == "slng" }
          if slng
            issues.concat(dump_data_map(data, slng))
          else
            issues << issue(
              severity: :error,
              message: "Please specify which languages and scripts this font supports.",
              location: "meta.slng",
            )
          end
          issues
        end

        def self.lacks_meta_table
          [issue(severity: :warning,
                 message: "This font file does not have a 'meta' table.",
                 location: "meta")]
        end
        private_class_method :lacks_meta_table

        def self.data_map_records(data)
          count = data.byteslice(12, 4).unpack1("N").to_i
          finish = 16 + (count * 12)
          return [] if finish > data.bytesize

          Array.new(count) do |index|
            offset = 16 + (index * 12)
            tag = data.byteslice(offset, 4)
            data_offset, data_length = data.byteslice(offset + 4, 8).unpack("NN")
            [tag, data_offset, data_length]
          end
        end
        private_class_method :data_map_records

        def self.dump_data_map(data, record)
          tag, offset, length = record
          payload = if offset + length <= data.bytesize
                      data.byteslice(offset, length)
                    else
                      raise "meta table data map out of bounds"
                    end
          tags = parse_script_lang_tags(payload)
          [issue(severity: :info,
                 message: debug_str(tags),
                 location: "meta.#{tag}")]
        end
        private_class_method :dump_data_map

        # VarLenArray<ScriptLangTag>: comma-terminated UTF-8 slices trimmed of
        # spaces and commas; invalid UTF-8 items are skipped.
        def self.parse_script_lang_tags(payload)
          tags = []
          rest = payload
          until rest.empty?
            comma = rest.index(",")
            finish = comma ? comma + 1 : rest.bytesize
            item = rest.byteslice(0, finish)
            rest = rest.byteslice(finish, rest.bytesize - finish) || ""
            item = item.dup.force_encoding(Encoding::UTF_8)
            next unless item.valid_encoding?

            tags << item.sub(/\A[ ,]+/, "").sub(/[ ,]+\z/, "")
          end
          tags.join(", ")
        end
        private_class_method :parse_script_lang_tags

        # Rust `{:?}` formatting for a str.
        def self.debug_str(text)
          out = +'"'
          text.each_char do |ch|
            out << case ch
                   when '"' then '\\"'
                   when "\\" then "\\\\"
                   when "\n" then "\\n"
                   when "\r" then "\\r"
                   when "\t" then "\\t"
                   when "\0" then "\\0"
                   else
                     cp = ch.ord
                     cp < 0x20 || cp == 0x7F ? format("\\u{%x}", cp) : ch
                   end
          end
          out << '"'
        end
        private_class_method :debug_str

        def self.code
          :"googlefonts/meta/script_lang_tags"
        end
      end
    end
  end
end
