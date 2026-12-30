# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Characters with the Unicode Soft_Dotted property lose their dot when
      # combined with marks that replace the dot. Only soft-dotted characters
      # that are actually covered by cmap are considered.
      #
      # Port of Fontspector's `soft_dotted` check (Google Fonts profile), with
      # harfrust shaping replaced by the local {GsubShaper} (Latin default
      # features) plus HarfBuzz's normalization (decompose / reorder /
      # recompose against the font's cmap), matching the native tier's
      # `Font::shape`.
      class SoftDottedCheck < Check
        SOFT_DOTTED_CHARS = [
          0x0069, 0x2148, 0x1D422, 0x1D456, 0x1D48A, 0x1D4BE, 0x1D4F2, 0x1D526, 0x1D55A, 0x1D58E, 0x1D5C2, 0x1D5F6, 0x1D62A, 0x1D65E, 0x1D692, 0x2071, 0x1D62, 0x012F, 0x1ECB, 0x1E2D, 0x0268, 0x1DA4, 0x1DF1A, 0x1D96, 0x006A, 0x2149, 0x1D423, 0x1D457, 0x1D48B, 0x1D4BF, 0x1D4F3, 0x1D527, 0x1D55B, 0x1D58F, 0x1D5C3, 0x1D5F7, 0x1D62B, 0x1D65F, 0x1D693, 0x02B2, 0x2C7C, 0x0249, 0x029D, 0x1DA8, 0x03F3, 0x0456, 0x0458
        ].freeze
        ORTHO_SOFT_DOTTED_STRINGS = [
          "i\u{030B}", "i\u{030D}", "i\u{1DC6}", "i\u{1DC7}", "i\u{0313}",
          "i\u{030A}", "i\u{0310}", "\u{0268}\u{0301}", "\u{0268}\u{0300}", "\u{0268}\u{0302}",
          "\u{0268}\u{030B}", "\u{0268}\u{030F}", "\u{0268}\u{030C}", "\u{0268}\u{0304}", "\u{0268}\u{0303}",
          "\u{0268}\u{0308}", "\u{0268}\u{0327}\u{0301}", "\u{0268}\u{0327}\u{0300}", "\u{0268}\u{0327}\u{0302}", "\u{0268}\u{0327}\u{030C}",
          "\u{0268}\u{0331}\u{0301}", "\u{0268}\u{0331}\u{0300}", "\u{0268}\u{0331}\u{0308}", "\u{012F}\u{0301}", "\u{012F}\u{0300}",
          "\u{012F}\u{0302}", "\u{012F}\u{0304}", "\u{012F}\u{0304}\u{0301}", "\u{012F}\u{0304}\u{0300}", "\u{012F}\u{0304}\u{0302}",
          "\u{012F}\u{0304}\u{030C}", "\u{012F}\u{0303}", "\u{012F}\u{030C}", "\u{1ECB}\u{0301}", "\u{1ECB}\u{0300}",
          "\u{1ECB}\u{0302}", "\u{1ECB}\u{0304}", "\u{1ECB}\u{0303}", "\u{1E2D}\u{0301}", "\u{1E2D}\u{0300}",
          "\u{1E2D}\u{0304}", "j\u{0301}", "j\u{0300}", "j\u{0304}", "j\u{0311}",
          "j\u{0303}", "j\u{0308}", "\u{0456}\u{0301}"
        ].freeze
        MARK_ABOVE = [
          0x0300, 0x0301, 0x0302, 0x0303, 0x0304, 0x0305, 0x0306, 0x0307, 0x0308, 0x0309,
          0x030A, 0x030B, 0x030C, 0x030D, 0x030E, 0x030F, 0x0310, 0x0311, 0x0312, 0x0313,
          0x0314, 0x033D, 0x033E, 0x033F, 0x0340, 0x0341, 0x0342, 0x0343, 0x0344, 0x0346,
          0x034A, 0x034B, 0x034C, 0x0350, 0x0351, 0x0352, 0x0357, 0x035B, 0x0363, 0x0364,
          0x0365, 0x0366, 0x0367, 0x0368, 0x0369, 0x036A, 0x036B, 0x036C, 0x036D, 0x036E,
          0x036F, 0x0483, 0x0484, 0x0485, 0x0486, 0x0487, 0x1AB0, 0x1AB1, 0x1AB2, 0x1AB3,
          0x1AB4, 0x1ABB, 0x1ABC, 0x1AC1, 0x1AC2, 0x1AC5, 0x1AC6, 0x1AC7, 0x1AC8, 0x1AC9,
          0x1ACB, 0x1ACC, 0x1ACD, 0x1ACE, 0x1DC0, 0x1DC1, 0x1DC3, 0x1DC4, 0x1DC5, 0x1DC6,
          0x1DC7, 0x1DC8, 0x1DC9, 0x1DCB, 0x1DCC, 0x1DD1, 0x1DD2, 0x1DD3, 0x1DD4, 0x1DD5,
          0x1DD6, 0x1DD7, 0x1DD8, 0x1DD9, 0x1DDA, 0x1DDB, 0x1DDC, 0x1DDD, 0x1DDE, 0x1DDF,
          0x1DE0, 0x1DE1, 0x1DE2, 0x1DE3, 0x1DE4, 0x1DE5, 0x1DE6, 0x1DE7, 0x1DE8, 0x1DE9,
          0x1DEA, 0x1DEB, 0x1DEC, 0x1DED, 0x1DEE, 0x1DEF, 0x1DF0, 0x1DF1, 0x1DF2, 0x1DF3,
          0x1DF4, 0x1DF5, 0x1DFB, 0x1DFE, 0x20D0, 0x20D1, 0x20D4, 0x20D5, 0x20D6, 0x20D7,
          0x20DB, 0x20DC, 0x20E1, 0x20E7, 0x20E9, 0x20F0, 0x2DE0, 0x2DE1, 0x2DE2, 0x2DE3,
          0x2DE4, 0x2DE5, 0x2DE6, 0x2DE7, 0x2DE8, 0x2DE9, 0x2DEA, 0x2DEB, 0x2DEC, 0x2DED,
          0x2DEE, 0x2DEF, 0x2DF0, 0x2DF1, 0x2DF2, 0x2DF3, 0x2DF4, 0x2DF5, 0x2DF6, 0x2DF7,
          0x2DF8, 0x2DF9, 0x2DFA, 0x2DFB, 0x2DFC, 0x2DFD, 0x2DFE, 0x2DFF, 0xA66F, 0xA674,
          0xA675, 0xA676, 0xA677, 0xA678, 0xA679, 0xA67A, 0xA67B, 0xA67C, 0xA67D, 0xA69E,
          0xA69F, 0x1E08F
        ].freeze
        MARK_NON_ABOVE = [
          0x0316, 0x0317, 0x0318, 0x0319, 0x031B, 0x031C, 0x031D, 0x031E, 0x031F, 0x0320,
          0x0321, 0x0322, 0x0323, 0x0324, 0x0325, 0x0326, 0x0327, 0x0328, 0x0329, 0x032A,
          0x032B, 0x032C, 0x032D, 0x032E, 0x032F, 0x0330, 0x0331, 0x0332, 0x0333, 0x0334,
          0x0335, 0x0336, 0x0337, 0x0338, 0x0339, 0x033A, 0x033B, 0x033C, 0x0347, 0x0348,
          0x0349, 0x034D, 0x034E, 0x034F, 0x0353, 0x0354, 0x0355, 0x0356, 0x0359, 0x035A,
          0x1AB5, 0x1AB6, 0x1AB7, 0x1AB8, 0x1AB9, 0x1ABA, 0x1ABD, 0x1ABE, 0x1ABF, 0x1AC0,
          0x1AC3, 0x1AC4, 0x1ACA, 0x1ACF, 0x1AD0, 0x1AD1, 0x1AD2, 0x1AD3, 0x1AD4, 0x1AD5,
          0x1AD6, 0x1AD7, 0x1AD8, 0x1AD9, 0x1ADA, 0x1ADB, 0x1ADC, 0x1ADD, 0x1ADE, 0x1ADF,
          0x1AE0, 0x1AE1, 0x1AE2, 0x1AE3, 0x1AE4, 0x1AE5, 0x1AE6, 0x1AE7, 0x1AE8, 0x1AE9,
          0x1AEA, 0x1AEB, 0x1AEC, 0x1AED, 0x1AEE, 0x1AEF, 0x1AF0, 0x1AF1, 0x1AF2, 0x1AF3,
          0x1AF4, 0x1AF5, 0x1AF6, 0x1AF7, 0x1AF8, 0x1AF9, 0x1AFA, 0x1AFB, 0x1AFC, 0x1AFD,
          0x1AFE, 0x1AFF, 0x1DC2, 0x1DCA, 0x1DCE, 0x1DCF, 0x1DD0, 0x1DF7, 0x1DF8, 0x1DF9,
          0x1DFA, 0x1DFD, 0x1DFF, 0x20D2, 0x20D3, 0x20D8, 0x20D9, 0x20DA, 0x20DD, 0x20DE,
          0x20DF, 0x20E0, 0x20E2, 0x20E3, 0x20E4, 0x20E5, 0x20E6, 0x20E8, 0x20EA, 0x20EB,
          0x20EC, 0x20ED, 0x20EE, 0x20EF, 0x20F1, 0x20F2, 0x20F3, 0x20F4, 0x20F5, 0x20F6,
          0x20F7, 0x20F8, 0x20F9, 0x20FA, 0x20FB, 0x20FC, 0x20FD, 0x20FE, 0x20FF
        ].freeze
        # rubocop:disable-next Metrics/CollectionLiteralLength -- Unicode combining class table
        CCC_NONZERO = {
          0x0300 => 230, 0x0301 => 230, 0x0302 => 230, 0x0303 => 230, 0x0304 => 230, 0x0305 => 230,
          0x0306 => 230, 0x0307 => 230, 0x0308 => 230, 0x0309 => 230, 0x030A => 230, 0x030B => 230,
          0x030C => 230, 0x030D => 230, 0x030E => 230, 0x030F => 230, 0x0310 => 230, 0x0311 => 230,
          0x0312 => 230, 0x0313 => 230, 0x0314 => 230, 0x0315 => 232, 0x0316 => 220, 0x0317 => 220,
          0x0318 => 220, 0x0319 => 220, 0x031A => 232, 0x031B => 216, 0x031C => 220, 0x031D => 220,
          0x031E => 220, 0x031F => 220, 0x0320 => 220, 0x0321 => 202, 0x0322 => 202, 0x0323 => 220,
          0x0324 => 220, 0x0325 => 220, 0x0326 => 220, 0x0327 => 202, 0x0328 => 202, 0x0329 => 220,
          0x032A => 220, 0x032B => 220, 0x032C => 220, 0x032D => 220, 0x032E => 220, 0x032F => 220,
          0x0330 => 220, 0x0331 => 220, 0x0332 => 220, 0x0333 => 220, 0x0334 => 1, 0x0335 => 1,
          0x0336 => 1, 0x0337 => 1, 0x0338 => 1, 0x0339 => 220, 0x033A => 220, 0x033B => 220,
          0x033C => 220, 0x033D => 230, 0x033E => 230, 0x033F => 230, 0x0340 => 230, 0x0341 => 230,
          0x0342 => 230, 0x0343 => 230, 0x0344 => 230, 0x0345 => 240, 0x0346 => 230, 0x0347 => 220,
          0x0348 => 220, 0x0349 => 220, 0x034A => 230, 0x034B => 230, 0x034C => 230, 0x034D => 220,
          0x034E => 220, 0x0350 => 230, 0x0351 => 230, 0x0352 => 230, 0x0353 => 220, 0x0354 => 220,
          0x0355 => 220, 0x0356 => 220, 0x0357 => 230, 0x0358 => 232, 0x0359 => 220, 0x035A => 220,
          0x035B => 230, 0x035C => 233, 0x035D => 234, 0x035E => 234, 0x035F => 233, 0x0360 => 234,
          0x0361 => 234, 0x0362 => 233, 0x0363 => 230, 0x0364 => 230, 0x0365 => 230, 0x0366 => 230,
          0x0367 => 230, 0x0368 => 230, 0x0369 => 230, 0x036A => 230, 0x036B => 230, 0x036C => 230,
          0x036D => 230, 0x036E => 230, 0x036F => 230, 0x0483 => 230, 0x0484 => 230, 0x0485 => 230,
          0x0486 => 230, 0x0487 => 230, 0x1AB0 => 230, 0x1AB1 => 230, 0x1AB2 => 230, 0x1AB3 => 230,
          0x1AB4 => 230, 0x1AB5 => 220, 0x1AB6 => 220, 0x1AB7 => 220, 0x1AB8 => 220, 0x1AB9 => 220,
          0x1ABA => 220, 0x1ABB => 230, 0x1ABC => 230, 0x1ABD => 220, 0x1ABF => 220, 0x1AC0 => 220,
          0x1AC1 => 230, 0x1AC2 => 230, 0x1AC3 => 220, 0x1AC4 => 220, 0x1AC5 => 230, 0x1AC6 => 230,
          0x1AC7 => 230, 0x1AC8 => 230, 0x1AC9 => 230, 0x1ACA => 220, 0x1ACB => 230, 0x1ACC => 230,
          0x1ACD => 230, 0x1ACE => 230, 0x1DC0 => 230, 0x1DC1 => 230, 0x1DC2 => 220, 0x1DC3 => 230,
          0x1DC4 => 230, 0x1DC5 => 230, 0x1DC6 => 230, 0x1DC7 => 230, 0x1DC8 => 230, 0x1DC9 => 230,
          0x1DCA => 220, 0x1DCB => 230, 0x1DCC => 230, 0x1DCD => 234, 0x1DCE => 214, 0x1DCF => 220,
          0x1DD0 => 202, 0x1DD1 => 230, 0x1DD2 => 230, 0x1DD3 => 230, 0x1DD4 => 230, 0x1DD5 => 230,
          0x1DD6 => 230, 0x1DD7 => 230, 0x1DD8 => 230, 0x1DD9 => 230, 0x1DDA => 230, 0x1DDB => 230,
          0x1DDC => 230, 0x1DDD => 230, 0x1DDE => 230, 0x1DDF => 230, 0x1DE0 => 230, 0x1DE1 => 230,
          0x1DE2 => 230, 0x1DE3 => 230, 0x1DE4 => 230, 0x1DE5 => 230, 0x1DE6 => 230, 0x1DE7 => 230,
          0x1DE8 => 230, 0x1DE9 => 230, 0x1DEA => 230, 0x1DEB => 230, 0x1DEC => 230, 0x1DED => 230,
          0x1DEE => 230, 0x1DEF => 230, 0x1DF0 => 230, 0x1DF1 => 230, 0x1DF2 => 230, 0x1DF3 => 230,
          0x1DF4 => 230, 0x1DF5 => 230, 0x1DF6 => 232, 0x1DF7 => 228, 0x1DF8 => 228, 0x1DF9 => 220,
          0x1DFA => 218, 0x1DFB => 230, 0x1DFC => 233, 0x1DFD => 220, 0x1DFE => 230, 0x1DFF => 220,
          0x20D0 => 230, 0x20D1 => 230, 0x20D2 => 1, 0x20D3 => 1, 0x20D4 => 230, 0x20D5 => 230,
          0x20D6 => 230, 0x20D7 => 230, 0x20D8 => 1, 0x20D9 => 1, 0x20DA => 1, 0x20DB => 230,
          0x20DC => 230, 0x20E1 => 230, 0x20E5 => 1, 0x20E6 => 1, 0x20E7 => 230, 0x20E8 => 220,
          0x20E9 => 230, 0x20EA => 1, 0x20EB => 1, 0x20EC => 220, 0x20ED => 220, 0x20EE => 220,
          0x20EF => 220, 0x20F0 => 230, 0x2DE0 => 230, 0x2DE1 => 230, 0x2DE2 => 230, 0x2DE3 => 230,
          0x2DE4 => 230, 0x2DE5 => 230, 0x2DE6 => 230, 0x2DE7 => 230, 0x2DE8 => 230, 0x2DE9 => 230,
          0x2DEA => 230, 0x2DEB => 230, 0x2DEC => 230, 0x2DED => 230, 0x2DEE => 230, 0x2DEF => 230,
          0x2DF0 => 230, 0x2DF1 => 230, 0x2DF2 => 230, 0x2DF3 => 230, 0x2DF4 => 230, 0x2DF5 => 230,
          0x2DF6 => 230, 0x2DF7 => 230, 0x2DF8 => 230, 0x2DF9 => 230, 0x2DFA => 230, 0x2DFB => 230,
          0x2DFC => 230, 0x2DFD => 230, 0x2DFE => 230, 0x2DFF => 230, 0xA66F => 230, 0xA674 => 230,
          0xA675 => 230, 0xA676 => 230, 0xA677 => 230, 0xA678 => 230, 0xA679 => 230, 0xA67A => 230,
          0xA67B => 230, 0xA67C => 230, 0xA67D => 230, 0xA69E => 230, 0xA69F => 230, 0x1E08F => 230
        }.freeze
        DECOMPOSITIONS = {
          0x012F => [0x0069, 0x0328].freeze,
          0x0340 => [0x0300].freeze,
          0x0341 => [0x0301].freeze,
          0x0343 => [0x0313].freeze,
          0x0344 => [0x0308, 0x0301].freeze,
          0x1E2D => [0x0069, 0x0330].freeze,
          0x1ECB => [0x0069, 0x0323].freeze,
        }.freeze
        COMPOSITIONS = {
          0x00690300 => 0x00EC, 0x00690301 => 0x00ED, 0x00690302 => 0x00EE, 0x00690303 => 0x0129,
          0x00690304 => 0x012B, 0x00690306 => 0x012D, 0x00690308 => 0x00EF, 0x00690309 => 0x1EC9,
          0x0069030C => 0x01D0, 0x0069030F => 0x0209, 0x00690311 => 0x020B, 0x00690323 => 0x1ECB,
          0x00690328 => 0x012F, 0x00690330 => 0x1E2D, 0x006A0302 => 0x0135, 0x006A030C => 0x01F0,
          0x00EF0301 => 0x1E2F, 0x04560308 => 0x0457
        }.freeze

        SOFT_SET = SOFT_DOTTED_CHARS.to_h { |cp| [cp, true] }.freeze
        ABOVE_SET = MARK_ABOVE.to_h { |cp| [cp, true] }.freeze
        NON_ABOVE_SET = MARK_NON_ABOVE.to_h { |cp| [cp, true] }.freeze
        ORTHO_SET = ORTHO_SOFT_DOTTED_STRINGS.to_h { |s| [s, true] }.freeze

        def self.call(font)
          mappings = cmap_mappings(font)
          cps = mappings.keys.sort
          softs = cps.select { |cp| SOFT_SET[cp] }
          above_chars = cps.select { |cp| ABOVE_SET[cp] }
          _non_above_chars = cps.select { |cp| NON_ABOVE_SET[cp] }
          return [] if softs.empty? || above_chars.empty?

          i_paths = contour_count(font, mappings, 0x0069)
          capi_paths = contour_count(font, mappings, 0x0049)
          dotlessi_paths = contour_count(font, mappings, 0x0131)
          return [] if i_paths == capi_paths || i_paths == dotlessi_paths

          # Fontspector also loops over soft + non_above + above strings, but
          # compares the shaped "[a|b|c]" against "a|b|c" (no brackets), which
          # can never be equal, so only soft + above strings can be reported.
          # Iteration is in sorted codepoint order (HashSet order is random in
          # Fontspector).
          fail_strings = []
          warn_strings = []
          softs.each do |soft|
            above_chars.each do |above|
              text = soft.chr(Encoding::UTF_8) + above.chr(Encoding::UTF_8)
              nominal = [mappings[soft], mappings[above]]
              normalized = normalize_text(text, mappings)
              shaped = GsubShaper.shape(font, normalized)
              next unless shaped == nominal

              if ORTHO_SET[text]
                fail_strings << text
              else
                warn_strings << text
              end
            end
          end

          message = +""
          unless fail_strings.empty?
            message << "The dot of soft dotted characters used in orthographies " \
                       "_must_ disappear in the following strings:\n\n" \
                       "#{bullet_list(fail_strings)}"
          end
          unless warn_strings.empty?
            message << "The dot of soft dotted characters _should_ disappear " \
                       "in other cases, for example:\n\n" \
                       "#{bullet_list(warn_strings)}"
          end
          return [] if message.empty?

          [issue(severity: :warning, message: message)]
        end

        def self.cmap_mappings(font)
          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          cmap ? cmap.unicode_mappings : {}
        end
        private_class_method :cmap_mappings

        def self.contour_count(font, mappings, cp)
          gid = mappings[cp]
          return 0 unless gid

          outline = begin
            OutlineExtractor.new(font).extract(gid)
          rescue StandardError
            nil
          end
          outline ? outline.contours.size : 0
        end
        private_class_method :contour_count

        def self.ccc(cp)
          CCC_NONZERO[cp] || 0
        end
        private_class_method :ccc

        def self.mark?(cp)
          ABOVE_SET[cp] || NON_ABOVE_SET[cp] ? true : false
        end
        private_class_method :mark?

        # HarfBuzz's `hb_ot_shape_normalize` (COMPOSED_DIACRITICS mode) for a
        # one-base-plus-marks string: canonical decomposition when every part
        # has a glyph, mark reordering by canonical combining class, and
        # recomposition when the composed character has a glyph.
        def self.normalize_text(text, mappings)
          buf = []
          text.each_codepoint do |cp|
            parts = DECOMPOSITIONS[cp]
            if parts&.all? { |p| mappings.key?(p) }
              parts.each { |p| buf << [p, mappings[p]] }
            else
              buf << [cp, mappings[cp] || 0]
            end
          end
          # Reorder: stable sort of runs of non-zero combining class.
          i = 0
          while i < buf.length
            if ccc(buf[i][0]).zero?
              i += 1
              next
            end
            j = i + 1
            j += 1 while j < buf.length && !ccc(buf[j][0]).zero?
            run = buf[i...j].each_with_index.sort_by do |(cp, _), idx|
              [ccc(cp), idx]
            end.map(&:first)
            buf[i...j] = run
            i = j + 1
          end
          # Recompose.
          out = []
          starter = 0
          first = buf.shift
          return [] if first.nil?

          out << first
          buf.each do |cp, gid|
            cur_ccc = ccc(cp)
            prev_ccc = ccc(out.last[0])
            if mark?(cp) && (starter == out.length - 1 || prev_ccc < cur_ccc)
              composed = COMPOSITIONS[((out[starter][0] << 16) | cp)]
              if composed && mappings.key?(composed)
                out[starter] = [composed, mappings[composed]]
                next
              end
            end
            out << [cp, gid]
            starter = out.length - 1 if cur_ccc.zero?
          end
          out.map { |_, gid| gid }
        end
        private_class_method :normalize_text

        def self.bullet_list(items)
          lines = items.first(9).map { |item| "* #{item}" }
          remainder = items.length - 9
          lines << "... and #{remainder} others" if remainder.positive?
          lines.join("\n")
        end
        private_class_method :bullet_list

        def self.code
          :soft_dotted
        end
      end
    end
  end
end
