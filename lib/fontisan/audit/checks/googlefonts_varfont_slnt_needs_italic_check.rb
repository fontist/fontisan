# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Variable fonts with a slnt axis should also have an ital axis.
      #
      # Port of Fontspector's `googlefonts/varfont/slnt_needs_italic` check.
      class GooglefontsVarfontSlntNeedsItalicCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          tags = fvar.axes.map { |a| a.axis_tag.to_s }
          return [] unless tags.include?("slnt")
          return [] if tags.include?("ital")

          [issue(
            severity: :warning,
            message: "This variable font has a 'slnt' (Slant) axis but no 'ital' " \
                     "axis. Google Workspace apps (Docs, Sheets, Slides) do " \
                     "not support the Slant axis for selecting italic styles. " \
                     "Please ensure this font family also includes a separate " \
                     "Italic file so that italic styles are accessible in " \
                     "Workspace applications.",
            location: "fvar.axes",
          )]
        end

        def self.code
          :"googlefonts/varfont/slnt_needs_italic"
        end
      end
    end
  end
end
