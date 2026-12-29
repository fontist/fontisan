# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Shared OS/2, name and scalar helpers for static instancers.
      module InstanceNaming
        WIDTH_CLASSES = [50, 62.5, 75, 87.5, 100, 112.5, 125, 150, 200].freeze

        private

        def round(value)
          (value + 0.5).floor
        end

        def update_os2(out)
          return unless out["OS/2"]

          os2 = out["OS/2"].dup
          if @location.key?("wght")
            os2[4, 2] = [@location["wght"].round.clamp(1, 1000)].pack("n")
          end
          if @location.key?("wdth")
            nearest = WIDTH_CLASSES.each_index.min_by do |i|
              (WIDTH_CLASSES[i] - @location["wdth"]).abs
            end
            os2[6, 2] = [nearest + 1].pack("n")
          end
          out["OS/2"] = os2
        end

        def update_name(out)
          return unless out["name"]

          rewriter = NameRewriter.new(out["name"])
          out["name"] = rewriter.rename(instance_label(rewriter)).to_binary
        end

        def instance_label(rewriter)
          match = AxisSpace.named_instances(@tables["fvar"]).find do |inst|
            @space.tags.each_with_index.all? do |tag, i|
              (inst[:values][i] - @location[tag]).abs < 1e-6
            end
          end
          named = match && rewriter.lookup(match[:name_id])
          return named if named

          parts = @space.axes.reject { |a| @location[a.tag] == a.default }
            .map { |a| "#{a.tag.capitalize}#{format_value(@location[a.tag])}" }
          parts.empty? ? "Regular" : parts.join(" ")
        end

        def format_value(value)
          value == value.to_i ? value.to_i.to_s : value.to_s
        end
      end
    end
  end
end
