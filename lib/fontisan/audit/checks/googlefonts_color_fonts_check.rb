# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Colour fonts must have the expected COLR/SVG table combination.
      #
      # Port of Fontspector's `googlefonts/color_fonts` check.
      class GooglefontsColorFontsCheck < Check
        NANOEMOJI_ADVICE = "You can do it by using the maximum_color tool " \
                           "provided by the nanoemoji project:\n" \
                           "https://github.com/googlefonts/nanoemoji"

        def self.call(font)
          colr_version = colr_version(font)
          has_colr = !colr_version.nil?
          has_svg = font.has_table?("SVG ")
          variable = font.has_table?("fvar")
          issues = []
          if has_colr
            if colr_version.zero? && has_svg
              issues << issue(
                severity: :error,
                message: "Font has a COLR v0 table, which is already widely " \
                         "supported, so the SVG table isn't needed.",
                location: "COLR",
              )
            elsif colr_version == 1 && !has_svg && !variable
              issues << issue(
                severity: :error,
                message: "Font has COLRv1 but no SVG table; for CORLv1, we " \
                         "require that an SVG table is present to support " \
                         "environments where the former is not supported yet." \
                         "\n#{NANOEMOJI_ADVICE}",
                location: "COLR",
              )
            end
          end
          if has_svg
            if variable
              issues << issue(
                severity: :error,
                message: "This is a variable font and SVG does not support " \
                         "OpenType Variations.\nPlease remove the SVG table " \
                         "from this font.",
                location: "SVG ",
              )
            end
            unless has_colr
              issues << issue(
                severity: :error,
                message: "Font only has an SVG table. Please add a COLR table " \
                         "as well.\n#{NANOEMOJI_ADVICE}",
                location: "SVG ",
              )
            end
          end
          issues
        end

        def self.colr_version(font)
          data = font.table_data("COLR")
          return nil if data.nil? || data.bytesize < 2

          data.byteslice(0, 2).unpack1("n")
        end
        private_class_method :colr_version

        def self.code
          :"googlefonts/color_fonts"
        end
      end
    end
  end
end
