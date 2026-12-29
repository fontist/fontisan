# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Static fonts autohinted with ttfautohint should carry the params in
      # their version string.
      #
      # Port of Fontspector's `googlefonts/has_ttfautohint_params` check.
      class GooglefontsHasTtfautohintParamsCheck < Check
        TTFAUTOHINT_RE = /ttfautohint \(v(.*)\) ([^;]*)/.freeze

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          issues = []
          passed = false
          name.name_records.each do |rec|
            next unless rec.name_id == 5

            value = rec.string
            next if value.nil?

            match = TTFAUTOHINT_RE.match(value)
            if match
              params = match[2]
              unless params.empty?
                issues << issue(
                  severity: :info,
                  message: "Font has ttfautohint params (#{params})",
                  location: "name.nameID.5",
                )
                passed = true
              end
            else
              passed = true
            end
          end
          unless passed
            issues << issue(
              severity: :error,
              message: "Font is lacking ttfautohint params on its version " \
                       "strings on the name table.",
              location: "name.nameID.5",
            )
          end
          issues
        end

        def self.code
          :"googlefonts/has_ttfautohint_params"
        end
      end
    end
  end
end
