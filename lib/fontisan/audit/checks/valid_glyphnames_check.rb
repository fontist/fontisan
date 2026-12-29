# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Glyph names must follow the PostScript naming conventions.
      #
      # Port of Fontspector's `valid_glyphnames` check.
      class ValidGlyphnamesCheck < Check
        ALLOWED_SPECIAL_CHARS = [".", "_"].freeze
        INVALID_NAMES_TAIL = "\n\n\n                A glyph name must be entirely comprised of characters\n                from the following set: A-Z a-z 0-9 .(period) _(underscore).\n                A glyph name must not start with a digit or period.\n                There are a few exceptions such as the special glyph '.notdef'.\n                The glyph names \"twocents\", \"a1\", and \"_\" are all valid,\n                while \"2cents\" and \".twocents\" are not.'"
        NBSP_WARN_NAMES = %w[nonbreakingspace nbspace u00A0 u000A0 u0000A0].freeze
        SPACE_WARN_NAMES = %w[uni0020 u0020 u00020 u000020].freeze

        def self.call(font)
          post = font.table("post")
          post.version
          raw_version = post.version_raw.to_i & 0xFFFFFFFF
          return [] if font.has_table?("CFF2")

          return [] if cid_keyed_cff?(font)
          if raw_version == 0x00030000 &&
              font.header.sfnt_version == 0x00010000
            return []
          end

          table = GlyphNames.table(font)
          bad_names = {}
          warn_names = {}
          all_names = {}
          duplicates = {}
          table.named_gids.each do |gid|
            name = table.name(gid, synthesize: false) || ""
            duplicates[name] = true if all_names.key?(name)
            case test_glyph_name(name)
            when :naughty then bad_names[name] = true
            when :long then warn_names[name] = true
            end
            all_names[name] = true
          end

          issues = []
          unless bad_names.empty?
            joined = bad_names.keys.sort.map { |n| debug_str(n) }.join(", ")
            issues << issue(severity: :error,
                            message: "The following glyph names do not comply " \
                                     "with naming conventions: #{joined}" \
                                     "#{INVALID_NAMES_TAIL}",
                            location: "post")
          end
          unless warn_names.empty?
            joined = warn_names.keys.sort.join(", ")
            issues << issue(severity: :warning,
                            message: "The following glyph names are too long: " \
                                     "#{debug_str(joined)}",
                            location: "post")
          end
          unless duplicates.empty?
            joined = duplicates.keys.sort.join(", ")
            issues << issue(severity: :error,
                            message: "These glyph names occur more than once: " \
                                     "#{debug_str(joined)}",
                            location: "post")
          end

          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          spacename = table.name_for_codepoint(cmap, 0x20)
          nbspname = table.name_for_codepoint(cmap, 0xA0)
          check_nbsp_name(spacename, nbspname, issues)
          check_space_name(spacename, issues)
          issues
        end

        def self.check_nbsp_name(spacename, nbspname, issues)
          return if nbspname.nil? || ["space", "uni00A0"].include?(nbspname)
          return if nbspname == spacename

          message = "Glyph 0x00A0 is called #{nbspname}; must be named 'uni00A0'."
          severity = if NBSP_WARN_NAMES.include?(nbspname)
                       :warning
                     else
                       :error
                     end
          issues << issue(severity: severity, message: message, location: "post")
        end
        private_class_method :check_nbsp_name

        def self.check_space_name(spacename, issues)
          return if spacename.nil? || spacename == "space"

          message = "Glyph 0x0020 is called #{spacename}; must be named 'space'."
          severity = if SPACE_WARN_NAMES.include?(spacename)
                       :warning
                     else
                       :error
                     end
          issues << issue(severity: severity, message: message, location: "post")
        end
        private_class_method :check_space_name

        def self.test_glyph_name(name)
          return :ok if name.start_with?(".null", ".notdef", ".ttfautohint")
          return :naughty if name.empty?

          first = name[0]
          first_ok = first.match?(/[A-Za-z]/) || first == "_"
          all_ok = name.each_char.all? do |ch|
            ch.match?(/[A-Za-z0-9]/) || ALLOWED_SPECIAL_CHARS.include?(ch)
          end
          return :naughty unless first_ok && all_ok && name.bytesize < 63
          return :long if name.bytesize > 31 && name.bytesize <= 63

          :ok
        end
        private_class_method :test_glyph_name

        def self.cid_keyed_cff?(font)
          return false unless font.has_table?("CFF ")

          cff = font.table("CFF ")
          return false unless cff

          top = cff.top_dict(0)
          top ? top.cid_font? : false
        rescue StandardError
          false
        end
        private_class_method :cid_keyed_cff?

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
                     if cp < 0x20 || cp == 0x7F
                       format("\\u{%x}", cp)
                     else
                       ch
                     end
                   end
          end
          out << '"'
        end
        private_class_method :debug_str

        def self.code
          :valid_glyphnames
        end
      end
    end
  end
end
