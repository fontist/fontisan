# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # Builds a CFF2 cubic path whose coordinates are blended numbers from a
      # flattened TrueType glyph (default points plus per-region deltas).
      #
      # The quadratic TrueType outline is raised to exact cubics, so every
      # default coordinate and every per-region delta is a linear combination
      # of the source point coordinates and deltas.
      class CubicVariablePath
        # Coordinate keys per command type.
        COORD_KEYS = {
          move_to: %i[x y],
          line_to: %i[x y],
          curve_to: %i[x1 y1 x2 y2 x y],
        }.freeze

        # @return [Array<Hash>] variable cubic commands
        attr_reader :commands

        # @return [Integer] region count
        attr_reader :region_count

        # Build the variable path from a flattened glyph.
        #
        # @param glyph [TrueTypeGeometry::FlattenedGlyph] flattened glyph
        # @return [CubicVariablePath]
        def self.from_flattened(glyph)
          linear = LinearPath.cubic_commands(glyph.end_pts, glyph.on_curve)
          base = LinearPath.evaluate_commands(linear, glyph.x, glyph.y)
          master_deltas = Array.new(glyph.region_count) do |region_index|
            LinearPath.evaluate_commands(
              linear,
              glyph.delta_x(region_index),
              glyph.delta_y(region_index),
            )
          end

          commands = base.each_with_index.map do |base_command, index|
            keys = COORD_KEYS.fetch(base_command[:type])
            command = { type: base_command[:type] }
            keys.each do |key|
              base_value = base_command[key]
              master_values = master_deltas.map do |delta_commands|
                base_value + delta_commands[index][key]
              end
              command[key] = BlendedNumber.from_masters(base_value,
                                                        master_values)
            end
            command
          end

          new(commands, glyph.region_count)
        end

        # @param commands [Array<Hash>]
        # @param region_count [Integer]
        def initialize(commands, region_count)
          @commands = commands
          @region_count = region_count
        end

        # @return [Boolean] true if any coordinate varies across regions
        def varying?
          @commands.any? do |command|
            COORD_KEYS.fetch(command[:type]).any? do |key|
              !command[key].zero_deltas?
            end
          end
        end
      end
    end
  end
end
