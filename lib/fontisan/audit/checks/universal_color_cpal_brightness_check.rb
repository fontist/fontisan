# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # COLRv0 layer colours must not be too dark or too bright.
      #
      # Port of Fontspector's `color_cpal_brightness` check.
      class UniversalColorCpalBrightnessCheck < Check
        MINIMUM_BRIGHTNESS = 0.1 * 256.0
        FOREGROUND_COLOR = 0xFFFF

        def self.call(font)
          return [] unless font.has_table?("CPAL")

          cpal = font.table("CPAL")
          return [] unless cpal

          colr = font.has_table?("COLR") ? font.table("COLR") : nil
          return [] if colr && colr.version.to_i != 0

          colors = cpal.color_records || []
          return [] if colors.empty?

          layers = colr ? colr.layer_records : nil
          return [] if layers.nil? || layers.empty?

          dark = {}
          layers.each do |layer|
            next if layer.palette_index == FOREGROUND_COLOR

            color = colors[layer.palette_index]
            raise "invalid-palette-index" if color.nil?

            brightness = ((color[:red] * 299.0) + (color[:green] * 587.0) +
                          (color[:blue] * 114.0)) / 1000.0
            unless (MINIMUM_BRIGHTNESS..(256.0 - MINIMUM_BRIGHTNESS)).cover?(brightness)
              dark[layer.glyph_id] = true
            end
          end
          return [] if dark.empty?

          bullets = dark.keys.sort.map { |gid| "* #{GlyphNames.name(font, gid)}" }.join("\n")
          [issue(
            severity: :warning,
            message: "These glyphs have layers with colors that are too dark " \
                     "or too bright:\n\n#{bullets}",
            location: "COLR.layerRecords",
          )]
        end

        def self.code
          :color_cpal_brightness
        end
      end
    end
  end
end
