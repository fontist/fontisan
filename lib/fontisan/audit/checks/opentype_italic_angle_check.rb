# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # post.italicAngle must be a sensible value matching the outlines and
      # the font style.
      #
      # Port of Fontspector's `opentype/italic_angle` check.
      class OpentypeItalicAngleCheck < Check
        TEST_CODEPOINTS = [0x7c, 0x5b, 0x48, 0x49].freeze

        def self.call(font)
          post = font.has_table?("post") ? font.table("post") : nil
          return [] unless post

          value = FontspectorUtil.f32(post.italic_angle)
          cmap = font.has_table?("cmap") ? font.table("cmap") : nil
          mappings = cmap ? cmap.unicode_mappings : {}
          gids = TEST_CODEPOINTS.filter_map { |cp| mappings[cp] }
          cubic = !font.has_table?("glyf")
          accessor = GlyphAccessor.new(font)
          outlines = {}
          bad_gids = []
          gids.each do |gid|
            outline = begin
              accessor.outline_for_id(gid)
            rescue StandardError
              nil
            end
            if outline.nil? || outline.points.empty?
              bad_gids << gid
            else
              outlines[gid] = outline
            end
          end

          calculated = nil
          gids.each do |gid|
            outline = outlines[gid]
            next unless outline

            bounds = OutlineGeometry.bounds_of_outline(outline)
            next if bounds.nil?
            next if bounds.all?(&:zero?)

            angle = OutlineGeometry.italic_angle_from_outline(outline, cubic: cubic)
            next if angle.nil?

            calculated = angle
            break
          end

          issues = []
          if calculated
            if calculated < 0.1 && value > 0.0
              issues << issue(
                severity: :warning,
                message: "The value of post.italicAngle is positive, which is " \
                         "likely a mistake and should become negative for " \
                         "right-leaning Italics.\npost.italicAngle: " \
                         "#{FontspectorUtil.f32_to_s(value)}\nangle calculated " \
                         "from outlines: #{format_angle(calculated)}",
                location: "post.italicAngle",
              )
            end
            if calculated > 0.1 && value < 0.0
              issues << issue(
                severity: :warning,
                message: "The value of post.italicAngle is negative, which is " \
                         "likely a mistake and should become positive for " \
                         "left-leaning Italics.\npost.italicAngle: " \
                         "#{FontspectorUtil.f32_to_s(value)}\nangle calculated " \
                         "from outlines: #{format_angle(calculated)}",
                location: "post.italicAngle",
              )
            end
          elsif value > 0.0
            issues << issue(
              severity: :warning,
              message: "The value of post.italicAngle is positive, which is " \
                       "likely a mistake and should become negative for " \
                       "right-leaning Italics. If this font is left-leaning, " \
                       "ignore this warning",
              location: "post.italicAngle",
            )
          end

          if value.abs > 90.0
            issues << issue(
              severity: :error,
              message: "The value of post.italicAngle is over 90°, which is " \
                       "surely a mistake.",
              location: "post.italicAngle",
            )
          end
          if value.abs > 30.0
            issues << issue(
              severity: :warning,
              message: "The value of post.italicAngle " \
                       "(#{FontspectorUtil.f32_to_s(value)}) is very high " \
                       "(over -30° or 30°, and should be confirmed.",
              location: "post.italicAngle",
            )
          elsif value.abs > 20.0
            issues << issue(
              severity: :warning,
              message: "The value of post.italicAngle " \
                       "(#{FontspectorUtil.f32_to_s(value)}) seem very high " \
                       "(over -20° or 20°, and should be confirmed.",
              location: "post.italicAngle",
            )
          end

          style = FontStyle.style(font)
          if style
            if style.include?("Italic")
              if value == 0.0
                issues << issue(
                  severity: :error,
                  message: "Font is italic, so post.italicAngle should be non-zero.",
                  location: "post.italicAngle",
                )
              end
            elsif value != 0.0
              issues << issue(
                severity: :error,
                message: "Font is not italic, so post.italicAngle should equal to zero.",
                location: "post.italicAngle",
              )
            end
          end

          unless bad_gids.empty?
            names = bad_gids.map { |gid| GlyphNames.name(font, gid) }
            bullets = names.first(9).map { |name| "* #{name}" }
            remainder = names.length - 9
            bullets << "... and #{remainder} others" if remainder.positive?
            issues << issue(
              severity: :warning,
              message: "The following glyphs were present but did not contain " \
                       "any outlines:\n\n#{bullets.join("\n")}",
              location: "post.italicAngle",
            )
          end
          issues
        end

        def self.format_angle(value)
          format("%.1f", value)
        end
        private_class_method :format_angle

        def self.code
          :"opentype/italic_angle"
        end
      end
    end
  end
end
