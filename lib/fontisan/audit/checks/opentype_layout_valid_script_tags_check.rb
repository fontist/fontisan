# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Script tags in GSUB/GPOS must be known OpenType script tags.
      #
      # Port of Fontspector's `opentype/layout_valid_script_tags` check.
      class OpentypeLayoutValidScriptTagsCheck < Check
        VALID_SCRIPT_TAGS = [
          "adlm", "ahom", "hluw", "arab", "armn", "avst",
          "bali", "bamu", "bass", "batk", "beng", "bng2",
          "berf", "bhks", "bopo", "brah", "brai", "bugi",
          "buhd", "byzm", "cans", "cari", "aghb", "cakm",
          "cham", "cher", "chrs", "hani", "copt", "cprt",
          "cpmn", "cyrl", "DFLT", "dsrt", "deva", "dev2",
          "diak", "dogr", "dupl", "egyp", "elba", "elym",
          "ethi", "gara", "geor", "glag", "goth", "gran",
          "grek", "gujr", "gjr2", "gong", "guru", "gur2",
          "gukh", "hang", "jamo", "rohg", "hano", "hatr",
          "hebr", "kana", "armi", "phli", "prti", "java",
          "jurc", "kthi", "knda", "knd2", "kana", "kawi",
          "kali", "khar", "kits", "khmr", "khoj", "sind",
          "krai", "lao ", "latn", "lepc", "limb", "lina",
          "linb", "lisu", "lyci", "lydi", "mahj", "maka",
          "mlym", "mlm2", "mand", "mani", "marc", "gonm",
          "math", "medf", "mtei", "mend", "merc", "mero",
          "plrd", "modi", "mong", "mroo", "mult", "musc",
          "mymr", "mym2", "nbat", "nagm", "nand", "newa",
          "talu", "nko ", "nshu", "hmnp", "orya", "ory2",
          "ogam", "olck", "onao", "ital", "hung", "narb",
          "perm", "xpeo", "sogo", "sarb", "orkh", "ougr",
          "osge", "osma", "hmng", "palm", "pauc", "phag",
          "phnx", "pcun", "phlp", "rjng", "runr", "samr",
          "saur", "seal", "shrd", "shaw", "sidd", "sidt",
          "sgnw", "sinh", "sogd", "sora", "soyo", "xsux",
          "sund", "sunu", "sylo", "syrc", "tglg", "tagb",
          "tale", "lana", "tavt", "tayo", "takr", "taml",
          "tml2", "tnsa", "tang", "telu", "tel2", "thaa",
          "thai", "tibt", "tfng", "tirh", "todr", "tols",
          "toto", "tutg", "ugar", "vai ", "vith", "wcho",
          "wara", "yezi", "yi  ", "zanb"
        ].freeze

        def self.call(font)
          bad = []
          script_tags(font).each do |tag|
            next if VALID_SCRIPT_TAGS.include?(tag)

            bad << tag unless bad.include?(tag)
          end
          return [] if bad.empty?

          [issue(severity: :error,
                 message: "The following invalid script tags were found in " \
                          "the font: #{bad.join(', ')}",
                 location: "GSUB/GPOS.scripts")]
        end

        def self.script_tags(font)
          %w[GSUB GPOS].flat_map do |tag|
            table = font.has_table?(tag) ? font.table(tag) : nil
            table ? Tables::LayoutCommon.script_tags(table) : []
          end
        end
        private_class_method :script_tags

        def self.code
          :"opentype/layout_valid_script_tags"
        end
      end
    end
  end
end
