# frozen_string_literal: true

require "yaml"

module Fontisan
  module Audit
    module Checks
      # Math signs conventionally share one advance width; outliers are
      # reported against the most common width.
      #
      # Port of Fontspector's `math_signs_width` check.
      class MathSignsWidthCheck < Check
        CONFIG_PATH = File.expand_path("../../config/math_signs_width.yml", __dir__).freeze
        CODEPOINTS = YAML.load_file(CONFIG_PATH)["codepoints"].freeze

        def self.codepoints
          CODEPOINTS
        end

        def self.call(font)
          cmap = font.table("cmap")
          hmtx = font.table("hmtx")
          hhea = font.table("hhea")
          maxp = font.table("maxp")
          return [] unless cmap && hmtx && hhea && maxp

          mappings = cmap.unicode_mappings
          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          widths = Hash.new { |h, k| h[k] = [] }
          codepoints.each do |cp|
            gid = mappings[cp]
            next if gid.nil?

            metric = hmtx.metric_for(gid)
            width = metric ? metric[:advance_width].to_i : 0
            widths[width] << gid
          end
          widths.each_value(&:uniq!)
          return [] if widths.size <= 1

          most_common, _glyphs = widths.max_by { |_w, g| g.size }
          num_glyphs = widths.values.sum(&:size)
          summary = widths.reject { |w, _| w == most_common }.map do |w, gids|
            names = gids.map { |gid| glyph_name(font, gid) }.join(", ")
            "width=#{w}: #{names}"
          end.join("\n")
          [issue(severity: :warning,
                 message: "The most common width is #{most_common} among a set of " \
                          "#{num_glyphs} math glyphs. The following math glyphs " \
                          "have a different width, though:\n#{summary}",
                 location: "hmtx.advanceWidth")]
        end

        def self.glyph_name(font, gid)
          post = font.table("post")
          return "glyph#{gid}" unless post

          names = post.glyph_names
          names && names[gid] && !names[gid].empty? ? names[gid] : "glyph#{gid}"
        rescue StandardError
          "glyph#{gid}"
        end
        private_class_method :glyph_name

        def self.code
          :math_signs_width
        end
      end
    end
  end
end
