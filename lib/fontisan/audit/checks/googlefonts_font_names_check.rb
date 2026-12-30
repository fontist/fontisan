# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Google Fonts naming rules: static subfamily names must be supported
      # styles, and the family/subfamily/full/PostScript/typographic names must
      # match the Google Fonts naming scheme.
      #
      # Port of Fontspector's `googlefonts/font_names` check.
      class GooglefontsFontNamesCheck < Check
        STATIC_STYLE_NAMES = ExpectedFontNames::STATIC_STYLE_NAMES
        GF_API_WEIGHT_NAMES = {
          100 => "Thin", 200 => "ExtraLight", 250 => "Thin",
          275 => "ExtraLight", 300 => "Light", 400 => "Regular",
          500 => "Medium", 600 => "SemiBold", 700 => "Bold",
          800 => "ExtraBold", 900 => "Black"
        }.freeze
        NAME_IDS = [
          [1, "Family Name"],
          [2, "Subfamily Name"],
          [4, "Full Name"],
          [6, "Postscript Name"],
          [16, "Typographic Family Name"],
          [17, "Typographic Subfamily Name"],
        ].freeze
        MORF_MESSAGE = "Font has a Morph axis. This check only works on " \
                       "fonts that have a wght axis. Since users can define " \
                       "their own stylenames for Morph families, please " \
                       "manually check that the family works on major " \
                       "platforms. You can use Agu Display as a reference."

        def self.call(font)
          fvar = font.has_table?("fvar") ? font.table("fvar") : nil
          if fvar&.axes&.any? { |axis| axis.axis_tag.to_s == "MORF" }
            return [issue(
              severity: :warning,
              message: MORF_MESSAGE,
              location: "fvar.axes.MORF",
            )]
          end
          records = ExpectedFontNames.name_records(font)
          unless font.has_table?("fvar")
            os2 = font.has_table?("OS/2") ? font.table("OS/2") : nil
            weight_class = os2.us_weight_class.to_i
            subfamily = ExpectedFontNames.best_name(records, [22, 17, 2]) ||
              "Regular"
            if !STATIC_STYLE_NAMES.include?(subfamily)
              return static_style_issues(subfamily, weight_class)
            end
          end
          check_expected_names(font, records)
        end

        def self.static_style_issues(subfamily_name, weight_class)
          if subfamily_name.downcase == "regular italic"
            return [issue(
              severity: :error,
              message: "Subfamily name should be 'Italic' not 'Regular Italic'",
              location: "name.nameID.2",
            )]
          end
          expected_style = weight_class == 400 ? nil : weight_name(weight_class)
          if expected_style
            return [issue(
              severity: :error,
              message: "Unsupported style name '#{subfamily_name}' for " \
                       "static font. OS/2 usWeightClass is #{weight_class}, " \
                       "so suggested style name is '#{expected_style}'.",
              location: "name.nameID.2",
            )]
          end
          closest = maybe_typo(subfamily_name)
          message =
            if closest
              "Unsupported style name '#{subfamily_name}' for static font. " \
                "Did you mean '#{closest}'?"
            else
              "Unsupported style name #{subfamily_name} for static font. " \
                "Expected one of #{STATIC_STYLE_NAMES.inspect}, got " \
                "'#{subfamily_name}'."
            end
          [issue(
            severity: :error,
            message: message,
            location: "name.nameID.2",
          )]
        end
        private_class_method :static_style_issues

        def self.check_expected_names(font, records)
          expected = ExpectedFontNames.build(font, records)
          rows = [["Name", "Current", "Expected"]]
          issues = []
          ok = true
          NAME_IDS.each do |name_id, label|
            current = ExpectedFontNames.best_name(records, [name_id]) || "N/A"
            expected_name = expected[name_id] || "N/A"
            if name_id == 4 && expected_name.include?(" Regular") &&
                current == expected_name.gsub(" Regular", "")
              issues << issue(
                severity: :warning,
                message: "Regular missing from full name",
                location: "name.nameID.4",
              )
            end
            if current == expected_name
              rows << [label, current, expected_name]
            else
              rows << [label, "**#{current}**", "**#{expected_name}**"]
              ok = false
            end
          end
          unless ok
            issues << issue(
              severity: :error,
              message: "Font names are incorrect:\n\n" \
                       "#{ExpectedFontNames.markdown_table(rows)}",
              location: "name",
            )
          end
          issues
        end
        private_class_method :check_expected_names

        def self.weight_name(weight)
          GF_API_WEIGHT_NAMES.fetch(weight, "bad value")
        end
        private_class_method :weight_name

        def self.maybe_typo(name)
          closest = nil
          min_distance = nil
          STATIC_STYLE_NAMES.each do |static_name|
            distance = edit_distance(name, static_name)
            if min_distance.nil? || distance < min_distance
              min_distance = distance
              closest = static_name
            end
          end
          min_distance <= 4 ? closest : nil
        end
        private_class_method :maybe_typo

        def self.edit_distance(left, right)
          a = left.chars
          b = right.chars
          return b.length if a.empty?
          return a.length if b.empty?

          previous = (0..b.length).to_a
          a.each_with_index do |ca, i|
            current = [i + 1]
            b.each_with_index do |cb, j|
              deletion = previous[j + 1] + 1
              insertion = current[j] + 1
              substitution = previous[j] + (ca == cb ? 0 : 1)
              current << [deletion, insertion, substitution].min
            end
            previous = current
          end
          previous[b.length]
        end
        private_class_method :edit_distance

        def self.code
          :"googlefonts/font_names"
        end
      end
    end
  end
end
