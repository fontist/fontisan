# frozen_string_literal: true

require "stringio"

module Fontisan
  module Audit
    module Checks
      # The slnt axis must use negative values for right-leaning glyphs.
      #
      # Port of Fontspector's `opentype/slant_direction` check.
      class OpentypeSlantDirectionCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          slnt = fvar.axes.find { |axis| axis.axis_tag.to_s == "slnt" }
          return [] unless slnt
          return [] unless font.has_table?("cmap")

          cmap = font.table("cmap")
          h_gid = cmap ? cmap.unicode_mappings[0x48] : nil
          return [] if h_gid.nil?

          min_delta = x_delta_at(font, h_gid, FontspectorUtil.f32(slnt.min_value))
          max_delta = x_delta_at(font, h_gid, FontspectorUtil.f32(slnt.max_value))
          return [] if min_delta.nil? || max_delta.nil?

          return [] if min_delta > max_delta

          [issue(
            severity: :error,
            message: "The right-leaning glyphs have a positive 'slnt' axis " \
                     "value, which is likely a mistake. It needs to be " \
                     "negative to lean rightwards.",
            location: "fvar.axes.slnt",
          )]
        end

        def self.x_delta_at(font, gid, slnt)
          tables = Fontisan::Variation::Instancing.for(
            font.table_data, { "slnt" => slnt }
          ).call
          bytes = Fontisan::FontWriter.write_font(tables)
          io = StringIO.new(bytes)
          instance = font.class.read(io)
          instance.initialize_storage
          instance.loading_mode = Fontisan::LoadingModes::FULL
          instance.read_table_data(io)
          outline = GlyphAccessor.new(instance).outline_for_id(gid)
          return nil unless outline

          cubic = !instance.has_table?("glyf")
          OutlineGeometry.x_delta(
            OutlineGeometry.outline_commands(outline, cubic: cubic),
          )
        rescue StandardError
          nil
        end
        private_class_method :x_delta_at

        def self.code
          :"opentype/slant_direction"
        end
      end
    end
  end
end
