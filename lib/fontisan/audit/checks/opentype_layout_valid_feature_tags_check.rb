# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Feature tags in GSUB/GPOS must be known OpenType tags, `ssXX`/`cvXX`
      # stylistic sets, or private tags of four uppercase letters.
      #
      # Port of Fontspector's `opentype/layout_valid_feature_tags` check.
      class OpentypeLayoutValidFeatureTagsCheck < Check
        VALID_FEATURE_TAGS = [
          "aalt", "abvf", "abvm", "abvs", "afrc", "akhn",
          "blwf", "blwm", "blws", "c2pc", "c2sc", "calt",
          "case", "ccmp", "cfar", "chws", "cjct", "clig",
          "cpct", "cpsp", "cswh", "curs", "dist", "dlig",
          "dnom", "dtls", "expt", "falt", "fin2", "fin3",
          "fina", "flac", "frac", "fwid", "half", "haln",
          "halt", "hist", "hkna", "hlig", "hngl", "hojo",
          "hwid", "init", "isol", "ital", "jalt", "jp04",
          "jp78", "jp83", "jp90", "kern", "lfbd", "liga",
          "ljmo", "lnum", "locl", "ltra", "ltrm", "mark",
          "med2", "medi", "mgrk", "mkmk", "mset", "nalt",
          "nlck", "nukt", "numr", "onum", "opbd", "ordn",
          "ornm", "palt", "pcap", "pkna", "pnum", "pref",
          "pres", "pstf", "psts", "pwid", "qwid", "rand",
          "rclt", "rkrf", "rlig", "rphf", "rtbd", "rtla",
          "rtlm", "ruby", "rvrn", "salt", "sinf", "size",
          "smcp", "smpl", "ssty", "stch", "subs", "sups",
          "swsh", "titl", "tjmo", "tnam", "tnum", "trad",
          "twid", "unic", "valt", "vatu", "vchw", "vert",
          "vhal", "vjmo", "vkna", "vkrn", "vpal", "vrt2",
          "vrtr", "zero"
        ].freeze

        def self.call(font)
          bad = []
          feature_tags(font).each do |tag|
            next if stylistic_set?(tag)
            next if VALID_FEATURE_TAGS.include?(tag)
            next if private_tag?(tag)

            bad << tag unless bad.include?(tag)
          end
          return [] if bad.empty?

          [issue(severity: :error,
                 message: "The following invalid feature tags were found in " \
                          "the font: #{bad.join(', ')}",
                 location: "GSUB/GPOS.features")]
        end

        def self.feature_tags(font)
          %w[GSUB GPOS].flat_map do |tag|
            table = font.has_table?(tag) ? font.table(tag) : nil
            table ? Tables::LayoutCommon.feature_tags(table) : []
          end
        end
        private_class_method :feature_tags

        def self.stylistic_set?(tag)
          tag.start_with?("ss", "cv") &&
            tag.bytes.each_with_index.all? do |byte, i|
              i < 2 || (byte >= 48 && byte <= 57)
            end
        end
        private_class_method :stylistic_set?

        def self.private_tag?(tag)
          tag.bytesize == 4 && tag.bytes.all? { |byte| byte >= 65 && byte <= 90 }
        end
        private_class_method :private_tag?

        def self.code
          :"opentype/layout_valid_feature_tags"
        end
      end
    end
  end
end
