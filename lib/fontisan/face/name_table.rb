# frozen_string_literal: true

module Fontisan
  module Face
    # Name-table string decoding and language resolution matching the
    # read-fonts / skrifa rules the Rust engine uses (and fontisan-rs's own
    # `Name::decode`).
    module NameTable
      # `name` ID constants used by the face facts.
      COPYRIGHT = 0
      FAMILY = 1
      SUBFAMILY = 2
      FULL_NAME = 4
      POSTSCRIPT_NAME = 6
      TYPOGRAPHIC_FAMILY = 16
      TYPOGRAPHIC_SUBFAMILY = 17
      WWS_FAMILY = 21
      WWS_SUBFAMILY = 22
      VARIATIONS_POSTSCRIPT_NAME_PREFIX = 25

      # Characters kept of one decoded name (a real family or style name is
      # far shorter).
      MAX_NAME_CHARS = 256

      # Most records examined for one name id.
      MAX_RECORDS = 256

      # The OpenType name language identifier to BCP-47 tag table, as
      # read-fonts 0.46 carries it (`tables/name/language.rs`, borrowed from
      # Skia; MIT OR Apache-2.0). Macintosh ids are <= 151, Windows ids >=
      # 0x0401; the two ranges do not overlap.
      # rubocop:disable Metrics/CollectionLiteralLength
      LANGUAGE_ID_TO_BCP47 = {
        0 => "en",
        1 => "fr",
        2 => "de",
        3 => "it",
        4 => "nl",
        5 => "sv",
        6 => "es",
        7 => "da",
        8 => "pt",
        9 => "nb",
        10 => "he",
        11 => "ja",
        12 => "ar",
        13 => "fi",
        14 => "el",
        15 => "is",
        16 => "mt",
        17 => "tr",
        18 => "hr",
        19 => "zh-Hant",
        20 => "ur",
        21 => "hi",
        22 => "th",
        23 => "ko",
        24 => "lt",
        25 => "pl",
        26 => "hu",
        27 => "et",
        28 => "lv",
        29 => "se",
        30 => "fo",
        31 => "fa",
        32 => "ru",
        33 => "zh-Hans",
        34 => "nl",
        35 => "ga",
        36 => "sq",
        37 => "ro",
        38 => "cs",
        39 => "sk",
        40 => "sl",
        41 => "yi",
        42 => "sr",
        43 => "mk",
        44 => "bg",
        45 => "uk",
        46 => "be",
        47 => "uz",
        48 => "kk",
        49 => "az-Cyrl",
        50 => "az-Arab",
        51 => "hy",
        52 => "ka",
        53 => "mo",
        54 => "ky",
        55 => "tg",
        56 => "tk",
        57 => "mn-Mong",
        58 => "mn-Cyrl",
        59 => "ps",
        60 => "ku",
        61 => "ks",
        62 => "sd",
        63 => "bo",
        64 => "ne",
        65 => "sa",
        66 => "mr",
        67 => "bn",
        68 => "as",
        69 => "gu",
        70 => "pa",
        71 => "or",
        72 => "ml",
        73 => "kn",
        74 => "ta",
        75 => "te",
        76 => "si",
        77 => "my",
        78 => "km",
        79 => "lo",
        80 => "vi",
        81 => "id",
        82 => "tl",
        83 => "ms-Latn",
        84 => "ms-Arab",
        85 => "am",
        86 => "ti",
        87 => "om",
        88 => "so",
        89 => "sw",
        90 => "rw",
        91 => "rn",
        92 => "ny",
        93 => "mg",
        94 => "eo",
        128 => "cy",
        129 => "eu",
        130 => "ca",
        131 => "la",
        132 => "qu",
        133 => "gn",
        134 => "ay",
        135 => "tt",
        136 => "ug",
        137 => "dz",
        138 => "jv-Latn",
        139 => "su-Latn",
        140 => "gl",
        141 => "af",
        142 => "br",
        143 => "iu",
        144 => "gd",
        145 => "gv",
        146 => "ga",
        147 => "to",
        148 => "el",
        149 => "kl",
        150 => "az-Latn",
        151 => "nn",
        0x0401 => "ar-SA",
        0x0402 => "bg-BG",
        0x0403 => "ca-ES",
        0x0404 => "zh-TW",
        0x0405 => "cs-CZ",
        0x0406 => "da-DK",
        0x0407 => "de-DE",
        0x0408 => "el-GR",
        0x0409 => "en-US",
        0x040a => "es-ES_tradnl",
        0x040b => "fi-FI",
        0x040c => "fr-FR",
        0x040d => "he-IL",
        0x040e => "hu-HU",
        0x040f => "is-IS",
        0x0410 => "it-IT",
        0x0411 => "ja-JP",
        0x0412 => "ko-KR",
        0x0413 => "nl-NL",
        0x0414 => "nb-NO",
        0x0415 => "pl-PL",
        0x0416 => "pt-BR",
        0x0417 => "rm-CH",
        0x0418 => "ro-RO",
        0x0419 => "ru-RU",
        0x041a => "hr-HR",
        0x041b => "sk-SK",
        0x041c => "sq-AL",
        0x041d => "sv-SE",
        0x041e => "th-TH",
        0x041f => "tr-TR",
        0x0420 => "ur-PK",
        0x0421 => "id-ID",
        0x0422 => "uk-UA",
        0x0423 => "be-BY",
        0x0424 => "sl-SI",
        0x0425 => "et-EE",
        0x0426 => "lv-LV",
        0x0427 => "lt-LT",
        0x0428 => "tg-Cyrl-TJ",
        0x0429 => "fa-IR",
        0x042a => "vi-VN",
        0x042b => "hy-AM",
        0x042c => "az-Latn-AZ",
        0x042d => "eu-ES",
        0x042e => "hsb-DE",
        0x042f => "mk-MK",
        0x0432 => "tn-ZA",
        0x0434 => "xh-ZA",
        0x0435 => "zu-ZA",
        0x0436 => "af-ZA",
        0x0437 => "ka-GE",
        0x0438 => "fo-FO",
        0x0439 => "hi-IN",
        0x043a => "mt-MT",
        0x043b => "se-NO",
        0x043e => "ms-MY",
        0x043f => "kk-KZ",
        0x0440 => "ky-KG",
        0x0441 => "sw-KE",
        0x0442 => "tk-TM",
        0x0443 => "uz-Latn-UZ",
        0x0444 => "tt-RU",
        0x0445 => "bn-IN",
        0x0446 => "pa-IN",
        0x0447 => "gu-IN",
        0x0448 => "or-IN",
        0x0449 => "ta-IN",
        0x044a => "te-IN",
        0x044b => "kn-IN",
        0x044c => "ml-IN",
        0x044d => "as-IN",
        0x044e => "mr-IN",
        0x044f => "sa-IN",
        0x0450 => "mn-Cyrl",
        0x0451 => "bo-CN",
        0x0452 => "cy-GB",
        0x0453 => "km-KH",
        0x0454 => "lo-LA",
        0x0456 => "gl-ES",
        0x0457 => "kok-IN",
        0x045a => "syr-SY",
        0x045b => "si-LK",
        0x045d => "iu-Cans-CA",
        0x045e => "am-ET",
        0x0461 => "ne-NP",
        0x0462 => "fy-NL",
        0x0463 => "ps-AF",
        0x0464 => "fil-PH",
        0x0465 => "dv-MV",
        0x0468 => "ha-Latn-NG",
        0x046a => "yo-NG",
        0x046b => "quz-BO",
        0x046c => "nso-ZA",
        0x046d => "ba-RU",
        0x046e => "lb-LU",
        0x046f => "kl-GL",
        0x0470 => "ig-NG",
        0x0478 => "ii-CN",
        0x047a => "arn-CL",
        0x047c => "moh-CA",
        0x047e => "br-FR",
        0x0480 => "ug-CN",
        0x0481 => "mi-NZ",
        0x0482 => "oc-FR",
        0x0483 => "co-FR",
        0x0484 => "gsw-FR",
        0x0485 => "sah-RU",
        0x0486 => "qut-GT",
        0x0487 => "rw-RW",
        0x0488 => "wo-SN",
        0x048c => "prs-AF",
        0x0491 => "gd-GB",
        0x0801 => "ar-IQ",
        0x0804 => "zh-Hans",
        0x0807 => "de-CH",
        0x0809 => "en-GB",
        0x080a => "es-MX",
        0x080c => "fr-BE",
        0x0810 => "it-CH",
        0x0813 => "nl-BE",
        0x0814 => "nn-NO",
        0x0816 => "pt-PT",
        0x081a => "sr-Latn-CS",
        0x081d => "sv-FI",
        0x082c => "az-Cyrl-AZ",
        0x082e => "dsb-DE",
        0x083b => "se-SE",
        0x083c => "ga-IE",
        0x083e => "ms-BN",
        0x0843 => "uz-Cyrl-UZ",
        0x0845 => "bn-BD",
        0x0850 => "mn-Mong-CN",
        0x085d => "iu-Latn-CA",
        0x085f => "tzm-Latn-DZ",
        0x086b => "quz-EC",
        0x0c01 => "ar-EG",
        0x0c04 => "zh-Hant",
        0x0c07 => "de-AT",
        0x0c09 => "en-AU",
        0x0c0a => "es-ES",
        0x0c0c => "fr-CA",
        0x0c1a => "sr-Cyrl-CS",
        0x0c3b => "se-FI",
        0x0c6b => "quz-PE",
        0x1001 => "ar-LY",
        0x1004 => "zh-SG",
        0x1007 => "de-LU",
        0x1009 => "en-CA",
        0x100a => "es-GT",
        0x100c => "fr-CH",
        0x101a => "hr-BA",
        0x103b => "smj-NO",
        0x1401 => "ar-DZ",
        0x1404 => "zh-MO",
        0x1407 => "de-LI",
        0x1409 => "en-NZ",
        0x140a => "es-CR",
        0x140c => "fr-LU",
        0x141a => "bs-Latn-BA",
        0x143b => "smj-SE",
        0x1801 => "ar-MA",
        0x1809 => "en-IE",
        0x180a => "es-PA",
        0x180c => "fr-MC",
        0x181a => "sr-Latn-BA",
        0x183b => "sma-NO",
        0x1c01 => "ar-TN",
        0x1c09 => "en-ZA",
        0x1c0a => "es-DO",
        0x1c1a => "sr-Cyrl-BA",
        0x1c3b => "sma-SE",
        0x2001 => "ar-OM",
        0x2009 => "en-JM",
        0x200a => "es-VE",
        0x201a => "bs-Cyrl-BA",
        0x203b => "sms-FI",
        0x2401 => "ar-YE",
        0x2409 => "en-029",
        0x240a => "es-CO",
        0x241a => "sr-Latn-RS",
        0x243b => "smn-FI",
        0x2801 => "ar-SY",
        0x2809 => "en-BZ",
        0x280a => "es-PE",
        0x281a => "sr-Cyrl-RS",
        0x2c01 => "ar-JO",
        0x2c09 => "en-TT",
        0x2c0a => "es-AR",
        0x2c1a => "sr-Latn-ME",
        0x3001 => "ar-LB",
        0x3009 => "en-ZW",
        0x300a => "es-EC",
        0x301a => "sr-Cyrl-ME",
        0x3401 => "ar-KW",
        0x3409 => "en-PH",
        0x340a => "es-CL",
        0x3801 => "ar-AE",
        0x380a => "es-UY",
        0x3c01 => "ar-BH",
        0x3c0a => "es-PY",
        0x4001 => "ar-QA",
        0x4009 => "en-IN",
        0x400a => "es-BO",
        0x4409 => "en-MY",
        0x440a => "es-SV",
        0x4809 => "en-SG",
        0x480a => "es-HN",
        0x4c0a => "es-NI",
        0x500a => "es-PR",
        0x540a => "es-US",
      }.freeze
      # rubocop:enable Metrics/CollectionLiteralLength

      module_function

      # The `name` table of +font+, or nil.
      def table(font)
        return nil unless font.has_table?("name")

        font.table("name")
      rescue StandardError
        nil
      end

      # The decoded (UTF-8) string of one name record, or nil for an empty or
      # out-of-range string. Mirrors `Name::decode` in fontisan-rs and the
      # facade's `decode_name`.
      def decode(name, record)
        storage = name.string_storage.to_s.b
        offset = record.string_offset.to_i
        length = record.string_length.to_i
        return nil if length.zero? || offset + length > storage.bytesize

        data = storage.byteslice(offset, length)
        case record.platform_id.to_i
        when 0, 3
          decode_utf16be(data)
        when 1
          data.bytes.map { |b| b < 0x80 ? b.chr(Encoding::UTF_8) : "\uFFFD" }.join
        else
          data.dup.force_encoding("UTF-8").scrub
        end
      end

      # UTF-16BE with U+FFFD for unpaired surrogates and an odd trailing byte,
      # byte-for-byte the same output as fontisan-rs `decode_utf16be`.
      def decode_utf16be(data)
        out = +""
        i = 0
        size = data.bytesize
        while i < size
          if i + 2 > size
            out << "\uFFFD"
            break
          end
          c1 = (data.getbyte(i) << 8) | data.getbyte(i + 1)
          i += 2
          if c1 >= 0xD800 && c1 < 0xDC00
            if i + 2 > size
              out << "\uFFFD"
              next
            end
            c2 = (data.getbyte(i) << 8) | data.getbyte(i + 1)
            if c2 >= 0xDC00 && c2 <= 0xDFFF
              i += 2
              out << (((c1 & 0x3FF) << 10) + (c2 & 0x3FF) + 0x10000).chr(Encoding::UTF_8)
            else
              out << "\uFFFD"
            end
          else
            out << (c1 >= 0xD800 && c1 <= 0xDFFF ? "\uFFFD" : c1.chr(Encoding::UTF_8))
          end
        end
        out
      end

      # BCP-47 tag for a name record's (platform, language), as
      # `read_fonts::tables::name::language_id_to_bcp47`. nil when the mapping
      # has no entry.
      def bcp47(platform_id, language_id)
        platform_id = platform_id.to_i
        language_id = language_id.to_i
        return nil unless (platform_id == 1 && language_id <= 151) ||
          (platform_id == 3 && language_id >= 0x0401)

        LANGUAGE_ID_TO_BCP47[language_id]
      end

      # The English (US) or first ranking of a record: 3 for en-US, 2 for en,
      # 1 for a language-less Unicode record, else 0.
      def language_rank(record)
        case bcp47(record.platform_id, record.language_id)
        when "en-US" then 3
        when "en" then 2
        when nil then record.platform_id.to_i.zero? ? 1 : 0
        else 0
        end
      end

      # Cap +string+ at MAX_NAME_CHARS characters.
      def capped(string)
        string.length > MAX_NAME_CHARS ? string[0, MAX_NAME_CHARS] : string
      end

      # Every decoded, capped string for +id+, in record order (at most
      # MAX_RECORDS matching records).
      def localized_strings(name, id)
        return [] unless name

        out = []
        seen = 0
        name.name_records.each do |record|
          next unless record.name_id.to_i == id

          seen += 1
          break if seen > MAX_RECORDS

          value = decode(name, record)
          out << capped(value) unless value.nil?
        end
        out
      end

      # The best English or first record for +id+ as skrifa's
      # `english_or_first`: en-US wins outright, then en, then a language-less
      # Unicode record, then the first record. nil when none decodes.
      def english_or_first(name, id)
        return nil unless name

        best = nil
        best_rank = -1
        seen = 0
        name.name_records.each do |record|
          next unless record.name_id.to_i == id

          seen += 1
          break if seen > MAX_RECORDS

          rank = language_rank(record)
          if rank == 3
            value = decode(name, record)
            return capped(value) unless value.nil?
          end
          next unless rank > best_rank

          best = record
          best_rank = rank
        end
        return nil unless best

        value = decode(name, best)
        value.nil? ? nil : capped(value)
      end

      # The first of +ids+ with a non-empty English-or-first string.
      def best(name, ids)
        ids.each do |id|
          value = english_or_first(name, id)
          return value if value && !value.empty?
        end
        nil
      end

      # Every localized (non-whitespace) string for +ids+, capped, sorted and
      # deduplicated; at most MAX_RECORDS matching records in total.
      def aliases(name, ids)
        return [] unless name

        names = []
        seen = 0
        ids.each do |id|
          name.name_records.each do |record|
            next unless record.name_id.to_i == id

            seen += 1
            break if seen > MAX_RECORDS

            value = decode(name, record)
            next if value.nil?

            value = capped(value)
            names << value unless value.chars.all? { |c| c.match?(/\s/) }
          end
        end
        names.sort.uniq
      end
    end
  end
end
