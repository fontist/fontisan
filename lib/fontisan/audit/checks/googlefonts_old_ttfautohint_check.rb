# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fonts must not be hinted with an outdated ttfautohint.
      #
      # Port of Fontspector's `googlefonts/old_ttfautohint` check.
      class GooglefontsOldTtfautohintCheck < Check
        LATEST_TTFAUTOHINT_VERSION = "1.8.4"
        VERSION_RE = /ttfautohint \(v(.*)\) ([^;]*)/

        def self.call(font)
          name = font.has_table?("name") ? font.table("name") : nil
          name&.decode_all_strings
          version_strings = []
          if name
            version_strings = name.name_records.filter_map do |rec|
              rec.string if rec.name_id == 5
            end
          end

          ttfa_version = version_strings.filter_map do |vstring|
            match = VERSION_RE.match(vstring)
            match && match[1]
          end.first

          if ttfa_version.nil?
            return [issue(
              severity: :info,
              message: "Could not detect which version of ttfautohint was used " \
                       "in this font. It is typically specified as a comment in " \
                       "the font version entries of the 'name' table. Such font " \
                       "version strings are currently: #{version_strings.join(', ')}",
              location: "name.nameID.5",
            )]
          end

          parsed = parse_version(ttfa_version)
          if parsed.nil?
            [issue(
              severity: :error,
              message: "Failed to parse ttfautohint version values: latest = " \
                       "'#{LATEST_TTFAUTOHINT_VERSION}'; used_in_font = " \
                       "'#{ttfa_version}'",
              location: "name.nameID.5",
            )]
          elsif version_less?(parsed, parse_version(LATEST_TTFAUTOHINT_VERSION))
            [issue(
              severity: :warning,
              message: "ttfautohint used in font = #{ttfa_version}; latest = " \
                       "#{LATEST_TTFAUTOHINT_VERSION}; Need to re-run with the " \
                       "newer version!",
              location: "name.nameID.5",
            )]
          else
            []
          end
        end

        # A semver 2.0 version: [major, minor, patch, prerelease_ids] where a
        # prerelease id is [:num, n] or [:alpha, s]; nil when invalid.
        def self.parse_version(version)
          core = version
          if (plus = core.index("+"))
            build = core[(plus + 1)..]
            core = core[0...plus]
            return nil unless build.split(".", -1).all? do |id|
              !id.empty? && id.match?(/\A[0-9A-Za-z-]+\z/)
            end
          end
          pre = nil
          if (dash = core.index("-"))
            pre = core[(dash + 1)..]
            core = core[0...dash]
          end
          parts = core.split(".", -1)
          return nil unless parts.length == 3

          nums = parts.map { |part| parse_num(part) }
          return nil if nums.any?(&:nil?)

          pre_ids = nil
          if pre
            pre_ids = []
            pre.split(".", -1).each do |id|
              return nil if id.empty? || !id.match?(/\A[0-9A-Za-z-]+\z/)

              if id.match?(/\A[0-9]+\z/)
                return nil if id.length > 1 && id.start_with?("0")

                value = parse_num(id)
                return nil if value.nil?

                pre_ids << [:num, value]
              else
                pre_ids << [:alpha, id]
              end
            end
          end
          [nums, pre_ids]
        end
        private_class_method :parse_version

        def self.parse_num(text)
          return nil if text.empty? || !text.match?(/\A[0-9]+\z/)
          return nil if text.length > 1 && text.start_with?("0")

          value = text.to_i
          value <= 18_446_744_073_709_551_615 ? value : nil
        end
        private_class_method :parse_num

        def self.version_less?(left, right)
          l = left[0]
          r = right[0]
          3.times do |i|
            return l[i] < r[i] if l[i] != r[i]
          end
          lp = left[1]
          rp = right[1]
          return false if lp.nil?
          return true if rp.nil?

          count = [lp.length, rp.length].min
          count.times do |i|
            a = lp[i]
            b = rp[i]
            next if a == b

            if a[0] == :num && b[0] == :num
              return a[1] < b[1]
            elsif a[0] == :num
              return true
            elsif b[0] == :num
              return false
            else
              return a[1] < b[1]
            end
          end
          lp.length < rp.length
        end
        private_class_method :version_less?

        def self.code
          :"googlefonts/old_ttfautohint"
        end
      end
    end
  end
end
