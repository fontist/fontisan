# frozen_string_literal: true

require "strscan"

module Fontisan
  module Ufo
    # Single-pass scanner for UFO `.glif` XML.
    #
    # The generic DOM path (Moxml.parse + XPath per element) costs about
    # half a millisecond per glyph on the compile benchmark. A `.glif`
    # document is a small, closed grammar, so this parser walks the XML
    # tokens directly and builds the same model objects as
    # Glyph#read_from. Anything outside the grammar raises
    # UnsupportedError and Glyph.from_glif falls back to the DOM reader,
    # keeping the full Moxml feature set (nested note markup, entity
    # declarations, ...) for unusual files.
    class GlifParser
      # Raised when the document is valid XML outside the fast grammar;
      # callers should fall back to the Moxml reader.
      class UnsupportedError < StandardError; end

      # A start tag with its raw attribute text and self-closing flag.
      # Attribute values may contain `>` when quoted, which is why the
      # quoted alternatives are part of the tag pattern.
      TAG_RE = /<([A-Za-z_][\w:.-]*)((?:\s+[A-Za-z_][\w:.-]*\s*=\s*(?:"[^"]*"|'[^']*'))*)\s*(\/?)>/
      CLOSE_TAG_RE = %r{</\s*([A-Za-z_][\w:.-]*)\s*>}
      ATTR_PAIR_RE = /([A-Za-z_][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')/
      COMMENT_RE = /<!--.*?-->/m
      PI_RE = /<\?.*?\?>/m
      CDATA_RE = /<!\[CDATA\[(.*?)\]\]>/m
      TEXT_RE = /[^<]+/

      ENTITY_MAP = {
        "amp" => "&",
        "lt" => "<",
        "gt" => ">",
        "quot" => '"',
        "apos" => "'",
      }.freeze

      EMPTY_ATTRS = {}.freeze

      # @param xml [String] the .glif XML body
      # @return [Glyph]
      def self.parse(xml)
        new(xml).parse
      end

      def initialize(xml)
        xml = xml.delete_prefix("\uFEFF")
        @source = xml
        @s = StringScanner.new(xml)
      end

      # @return [Glyph]
      def parse
        skip_misc
        raise UnsupportedError, "empty glif" if @s.eos?

        name, attrs, self_closing = scan_open_tag
        raise UnsupportedError, "root is <#{name}>" unless name == "glyph"

        glyph = Glyph.new(name: attrs["name"])
        if self_closing
          ensure_eof
          return glyph
        end

        parse_glyph_body(glyph)
        ensure_eof
        glyph
      end

      private

      def parse_glyph_body(glyph)
        advance_seen = false
        image_seen = false
        lib_seen = false
        note_seen = false

        loop do
          skip_misc
          raise UnsupportedError, "unterminated <glyph>" if @s.eos?

          if @s.check(%r{</})
            close = scan_close_tag
            raise UnsupportedError, "unexpected </#{close}>" unless close == "glyph"

            return
          end

          name, attrs, self_closing = scan_open_tag
          case name
          when "advance"
            skip_element(name, self_closing)
            next if advance_seen

            advance_seen = true
            glyph.width = attrs["width"].to_f if attrs["width"]
            glyph.height = attrs["height"].to_f if attrs["height"]
          when "unicode"
            text = self_closing ? "" : read_text_content("unicode")
            hex = attrs.key?("hex") ? attrs["hex"] : text
            glyph.add_unicode(hex.to_i(16)) if hex
          when "outline"
            if self_closing
              next
            end

            parse_outline(glyph)
          when "anchor"
            skip_element(name, self_closing)
            glyph.add_anchor(Anchor.new(
                               x: attrs["x"].to_f,
                               y: attrs["y"].to_f,
                               name: attrs["name"],
                               identifier: attrs["identifier"],
                             ))
          when "guideline"
            skip_element(name, self_closing)
            glyph.add_guideline(Guideline.new(
                                  x: attrs["x"].to_f,
                                  y: attrs["y"].to_f,
                                  angle: attrs["angle"]&.to_f,
                                  name: attrs["name"],
                                  identifier: attrs["identifier"],
                                ))
          when "image"
            skip_element(name, self_closing)
            next if image_seen

            image_seen = true
            next unless attrs["fileName"]

            glyph.add_image(Image.new(
                              file_name: attrs["fileName"],
                              transformation: read_transformation(attrs),
                              color: attrs["color"],
                            ))
          when "lib"
            if lib_seen
              skip_element(name, self_closing)
            else
              lib_seen = true
              parse_lib(glyph, self_closing)
            end
          when "note"
            if note_seen
              skip_element(name, self_closing)
              next
            end

            note_seen = true
            glyph.note = self_closing ? "" : read_text_content("note")
          else
            skip_element(name, self_closing)
          end
        end
      end

      def parse_outline(glyph)
        loop do
          skip_misc
          raise UnsupportedError, "unterminated <outline>" if @s.eos?

          if @s.check(%r{</})
            close = scan_close_tag
            raise UnsupportedError, "unexpected </#{close}>" unless close == "outline"

            return
          end

          name, attrs, self_closing = scan_open_tag
          case name
          when "contour"
            add_contour(glyph, attrs, self_closing)
          when "component"
            skip_element(name, self_closing)
            glyph.add_component(read_component(attrs))
          else
            skip_element(name, self_closing)
          end
        end
      end

      def add_contour(glyph, _attrs, self_closing)
        points = []
        unless self_closing
          loop do
            skip_misc
            raise UnsupportedError, "unterminated <contour>" if @s.eos?

            if @s.check(%r{</})
              close = scan_close_tag
              raise UnsupportedError, "unexpected </#{close}>" unless close == "contour"

              break
            end

            name, attrs, point_self_closing = scan_open_tag
            if name == "point"
              skip_element(name, point_self_closing)
              points << Point.new(
                x: attrs["x"].to_f,
                y: attrs["y"].to_f,
                type: attrs["type"] || "offcurve",
                smooth: attrs["smooth"] == "yes",
              )
            else
              skip_element(name, point_self_closing)
            end
          end
        end

        glyph.add_contour(Contour.new(points))
      end

      def read_component(attrs)
        Component.new(
          base_glyph: attrs["base"],
          transformation: read_transformation(attrs),
          identifier: attrs["identifier"],
        )
      end

      def read_transformation(attrs)
        return nil unless attrs["xScale"] || attrs["yScale"] ||
          attrs["xyScale"] || attrs["yxScale"] ||
          attrs["xOffset"] || attrs["yOffset"]

        Transformation.new(
          a: attrs["xScale"]&.to_f || 1.0,
          b: attrs["xyScale"].to_f,
          c: attrs["yxScale"].to_f,
          d: attrs["yScale"]&.to_f || 1.0,
          e: attrs["xOffset"].to_f,
          f: attrs["yOffset"].to_f,
        )
      end

      def parse_lib(glyph, self_closing)
        return if self_closing

        dict_seen = false
        loop do
          skip_misc
          raise UnsupportedError, "unterminated <lib>" if @s.eos?

          if @s.check(%r{</})
            close = scan_close_tag
            raise UnsupportedError, "unexpected </#{close}>" unless close == "lib"

            return
          end

          name, _attrs, node_self_closing = scan_open_tag
          if name == "dict" && !dict_seen
            dict_seen = true
            dict = node_self_closing ? {} : parse_dict
            glyph.lib = Lib.new(dict)
          else
            skip_element(name, node_self_closing)
          end
        end
      end

      def parse_dict
        result = {}
        loop do
          skip_misc
          raise UnsupportedError, "unterminated <dict>" if @s.eos?

          if @s.check(%r{</})
            close = scan_close_tag
            raise UnsupportedError, "unexpected </#{close}>" unless close == "dict"

            return result
          end

          name, _attrs, self_closing = scan_open_tag
          raise UnsupportedError, "dict child is <#{name}>" unless name == "key"

          key = self_closing ? "" : read_text_content("key")
          skip_misc
          raise UnsupportedError, "dict key without value" if @s.eos? || @s.check(%r{</})

          value_name, value_attrs, value_self_closing = scan_open_tag
          result[key] = parse_plist_value(value_name, value_attrs, value_self_closing)
        end
      end

      def parse_array
        result = []
        loop do
          skip_misc
          raise UnsupportedError, "unterminated <array>" if @s.eos?

          if @s.check(%r{</})
            close = scan_close_tag
            raise UnsupportedError, "unexpected </#{close}>" unless close == "array"

            return result
          end

          name, attrs, self_closing = scan_open_tag
          result << parse_plist_value(name, attrs, self_closing)
        end
      end

      def parse_plist_value(name, _attrs, self_closing)
        case name
        when "string"
          self_closing ? "" : read_text_content("string")
        when "integer"
          (self_closing ? "" : read_text_content("integer")).to_i
        when "real"
          (self_closing ? "" : read_text_content("real")).to_f
        when "true"
          skip_element(name, self_closing)
          true
        when "false"
          skip_element(name, self_closing)
          false
        when "array"
          self_closing ? [] : parse_array
        when "dict"
          self_closing ? {} : parse_dict
        else
          skip_element(name, self_closing)
          nil
        end
      end

      def scan_open_tag
        match = @s.scan(TAG_RE)
        raise UnsupportedError, "malformed tag at #{@s.pos}" unless match

        name = @s[1]
        raw_attrs = @s[2]
        self_closing = @s[3] == "/"
        attrs = raw_attrs.empty? ? EMPTY_ATTRS : parse_attrs(raw_attrs)
        [name, attrs, self_closing]
      end

      def scan_close_tag
        match = @s.scan(CLOSE_TAG_RE)
        raise UnsupportedError, "malformed close tag at #{@s.pos}" unless match

        @s[1]
      end

      def parse_attrs(raw)
        attrs = {}
        scanner = StringScanner.new(raw)
        until scanner.eos?
          scanner.skip(/\s+/)
          break if scanner.eos?

          unless scanner.scan(ATTR_PAIR_RE)
            raise UnsupportedError, "malformed attributes: #{raw}"
          end

          name = scanner[1]
          value = scanner[2] || scanner[3]
          attrs[name] = value.include?("&") ? decode_entities(value) : value
        end
        attrs
      end

      # Read character data up to the matching close tag, decoding
      # entities and CDATA. Nested elements are outside the fast
      # grammar (e.g. markup inside <note>) and trigger the fallback.
      def read_text_content(close_name)
        buffer = +""
        loop do
          if @s.scan(TEXT_RE)
            buffer << decode_entities(@s.matched)
          elsif @s.scan(CDATA_RE)
            buffer << @s[1]
          elsif @s.scan(COMMENT_RE) || @s.scan(PI_RE)
            next
          elsif @s.check(%r{</})
            name = scan_close_tag
            raise UnsupportedError, "unexpected </#{name}>" unless name == close_name

            return buffer
          else
            raise UnsupportedError, "markup inside <#{close_name}>"
          end
          raise UnsupportedError, "unterminated <#{close_name}>" if @s.eos?
        end
      end

      # Consume an element and its subtree. Used for elements the
      # reader ignores and for non-self-closing leaves whose content is
      # not used (e.g. an <advance/> written as a pair).
      def skip_element(name, self_closing)
        return if self_closing

        depth = 1
        loop do
          if @s.scan(TEXT_RE)
            next
          elsif @s.scan(COMMENT_RE) || @s.scan(PI_RE) || @s.scan(CDATA_RE)
            next
          elsif @s.check(%r{</})
            scan_close_tag
            depth -= 1
            return if depth.zero?
          else
            _child, _attrs, child_self_closing = scan_open_tag
            depth += 1 unless child_self_closing
          end
          raise UnsupportedError, "unterminated <#{name}>" if @s.eos?
        end
      end

      # Skip inter-element whitespace, comments, and processing
      # instructions. Any other `<!` construct (DOCTYPE, entity
      # declarations) falls back to the DOM reader.
      def skip_misc
        loop do
          @s.skip(TEXT_RE)
          next if @s.scan(COMMENT_RE) || @s.scan(PI_RE)

          if @s.check(/<!/)
            raise UnsupportedError, "unsupported declaration"
          end

          break
        end
      end

      def ensure_eof
        skip_misc
        raise UnsupportedError, "trailing content" unless @s.eos?
      end

      def decode_entities(str)
        return str unless str.include?("&")

        out = +""
        pos = 0
        while (amp = str.index("&", pos))
          out << str[pos...amp]
          semi = str.index(";", amp + 1)
          raise UnsupportedError, "unterminated entity" unless semi

          out << decode_entity(str[(amp + 1)...semi])
          pos = semi + 1
        end
        out << str[pos..]
        out
      end

      def decode_entity(ref)
        mapped = ENTITY_MAP[ref]
        return mapped if mapped

        code =
          if ref.start_with?("#x", "#X")
            ref[2..].to_i(16)
          elsif ref.start_with?("#")
            ref[1..].to_i
          else
            raise UnsupportedError, "unknown entity &#{ref};"
          end
        raise UnsupportedError, "invalid character reference &#{ref};" if
          code <= 0 || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)

        [code].pack("U")
      end
    end
  end
end
