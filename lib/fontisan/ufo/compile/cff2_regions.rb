# frozen_string_literal: true

module Fontisan
  module Ufo
    module Compile
      # Builds CFF2 variation regions from normalized master locations.
      #
      # Mirrors fontTools.varLib.models.VariationModel:
      #   - The default master sits at the design-space origin (0 on every
      #     axis) and is supplied separately by the compiler.
      #   - Each variation master supplies a normalized location in
      #     [-1, 1]. Its support is derived from that location:
      #     positive peaks get (0, peak, 1); negative peaks get (-1, peak, 0).
      #   - Support boxes are split where an earlier master lies inside a
      #     later master's box, so intermediate masters interpolate
      #     correctly.
      #   - Duplicate locations are deduplicated (first master wins) and
      #     masters at the origin are ignored.
      #
      # Delta weights are exposed so the charstring builder can compute
      # model deltas (not raw master-minus-default values), which is
      # required when supports overlap in multi-master or multi-axis
      # designs.
      #
      # @see https://learn.microsoft.com/en-us/typography/opentype/spec/otvarcommonformats
      module Cff2Regions
        F2DOT14_SCALE = 16_384.0
        F2DOT14_MIN = -16_384.0
        F2DOT14_MAX = 16_384.0

        # Resolve master locations and build the variation model.
        #
        # @param masters [Array<Hash, Fontisan::Ufo::Font>] master specs
        #   Each hash may carry :font and either :location (Hash mapping
        #   axis tag => normalized value, or Array of normalized values in
        #   axis order) or legacy :axes. Legacy :axes may be a location
        #   Hash, a numeric Array, or an Array of fvar axis definitions
        #   (in which case master i maps to axis i, as before).
        # @param axis_count [Integer, nil] number of axes
        # @param axes [Array<Hash>, nil] fvar axis definitions; defines the
        #   axis order used when locations are keyed by tag
        # @return [Hash] :axis_count, :model, :masters (in model order),
        #   :locations, :regions (one per axis, per region),
        #   :delta_weights (one Hash per region)
        def self.build(masters, axis_count: nil, axes: nil)
          resolver = Resolver.new(masters, axis_count: axis_count,
                                           axes: axes)
          model = VariationModel.new([{}] + resolver.locations,
                                     axis_count: resolver.axis_count)
          ordered = model.master_order.map { |idx| resolver.entries[idx - 1] }
          {
            axis_count: resolver.axis_count,
            model: model,
            masters: ordered.map { |entry| entry[:master] },
            locations: ordered.map { |entry| entry[:location] },
            regions: model.regions,
            delta_weights: model.master_delta_weights,
          }
        end

        # Resolves per-master normalized locations into axis-indexed arrays.
        class Resolver
          attr_reader :axis_count, :entries, :locations

          # @param masters [Array<Hash, Fontisan::Ufo::Font>]
          # @param axis_count [Integer, nil]
          # @param axes [Array<Hash>, nil]
          def initialize(masters, axis_count: nil, axes: nil)
            @masters = Array(masters)
            @explicit_axis_count = axis_count if axis_count&.positive?
            @axes = axes
            @axis_tags = resolve_axis_tags
            @axis_count = resolve_axis_count
            @tag_index = build_tag_index
            build_entries
          end

          private

          def fetch_key(hash, key)
            return nil unless hash.is_a?(Hash)
            return hash[key] if hash.key?(key)

            hash[key.to_s]
          end

          def location_like?(value)
            if value.is_a?(Array)
              value.all?(Numeric)
            elsif value.is_a?(Hash)
              value.values.all?(Numeric)
            else
              false
            end
          end

          def raw_locations
            @raw_locations ||= @masters.each_with_index.map do |master, idx|
              raw = if master.is_a?(Hash)
                      loc = fetch_key(master, :location)
                      loc = fetch_key(master, :axes) if loc.nil?
                      location_like?(loc) ? loc : nil
                    end
              { raw: raw, master: master, index: idx }
            end
          end

          def tags_from_axes(axes)
            return nil unless axes.is_a?(Array) && !axes.empty?

            axes.map do |axis|
              if axis.is_a?(Hash)
                (axis[:tag] || axis["tag"])&.to_s
              elsif axis.respond_to?(:tag)
                axis.tag.to_s
              else
                axis.to_s
              end
            end
          end

          def master_axes_definitions
            @masters.each do |master|
              next unless master.is_a?(Hash)

              candidate = fetch_key(master, :axes)
              next unless candidate.is_a?(Array) && !candidate.empty?
              next unless candidate.all? do |axis|
                axis.is_a?(Hash) && (axis[:tag] || axis["tag"])
              end

              return candidate
            end
            nil
          end

          def resolve_axis_tags
            explicit = tags_from_axes(@axes)
            return explicit if explicit

            definitions = master_axes_definitions
            tags = definitions ? tags_from_axes(definitions) : nil
            return tags if tags

            first_seen = []
            raw_locations.each do |entry|
              next unless entry[:raw].is_a?(Hash)

              entry[:raw].each_key do |key|
                next if key.is_a?(Integer)

                tag = key.to_s
                first_seen << tag unless first_seen.include?(tag)
              end
            end
            first_seen.empty? ? nil : first_seen
          end

          def resolve_axis_count
            inferred = @axis_tags ? @axis_tags.size : 0
            raw_locations.each do |entry|
              raw = entry[:raw]
              case raw
              when Array
                inferred = [inferred, raw.size].max
              when Hash
                int_keys = raw.keys.grep(Integer)
                inferred = [inferred, int_keys.max + 1].max if int_keys.any?
              end
            end
            inferred = @axes.size if @axes.is_a?(Array) && inferred.zero?
            count = @explicit_axis_count || inferred
            count.zero? ? 1 : count
          end

          def build_tag_index
            return nil unless @axis_tags

            @axis_tags.each_with_index.to_h { |tag, idx| [tag.to_s, idx] }
          end

          def quantize(value)
            unless value.is_a?(Numeric)
              raise ArgumentError, "master location value must be numeric: " \
                                   "#{value.inspect}"
            end

            scaled = (Float(value) * F2DOT14_SCALE).round
            scaled = scaled.clamp(F2DOT14_MIN, F2DOT14_MAX).to_i
            quantized = scaled / F2DOT14_SCALE
            quantized.zero? ? 0.0 : quantized
          end

          def legacy_location(master_index)
            location = Array.new(@axis_count, 0.0)
            location[master_index] = 1.0 if master_index < @axis_count
            location
          end

          def axis_index_for(key)
            if key.is_a?(Integer)
              index = key
            elsif @tag_index
              index = @tag_index[key.to_s]
              unless index
                raise ArgumentError, "unknown axis tag in master location: " \
                                     "#{key.inspect}"
              end
            else
              raise ArgumentError, "master location must use integer axis " \
                                   "indices when no axis tags are known: " \
                                   "#{key.inspect}"
            end
            unless index.between?(0, @axis_count - 1)
              raise ArgumentError, "axis index #{index} out of range for " \
                                   "#{@axis_count} axes"
            end
            index
          end

          def convert_location(raw, master_index)
            case raw
            when nil
              legacy_location(master_index)
            when Array
              if raw.size > @axis_count
                raise ArgumentError, "master location has #{raw.size} " \
                                     "coordinates but font has #{@axis_count} axes"
              end
              raw.map { |value| quantize(value) } +
                Array.new(@axis_count - raw.size, 0.0)
            when Hash
              location = Array.new(@axis_count, 0.0)
              raw.each do |key, value|
                next if value.nil?

                location[axis_index_for(key)] = quantize(value)
              end
              location
            else
              raise ArgumentError, "invalid master location: #{raw.inspect}"
            end
          end

          def build_entries
            seen = {}
            @entries = []
            raw_locations.each do |entry|
              location = convert_location(entry[:raw], entry[:index])
              location_hash = {}
              location.each_with_index do |value, axis|
                location_hash[axis] = value unless value.zero?
              end
              # A master at the origin is the default master, and equivalent
              # locations produce equivalent regions: keep the first only.
              next if location_hash.empty? || seen[location_hash]

              seen[location_hash] = true
              @entries << {
                master: entry[:master],
                location: location,
                location_hash: location_hash,
              }
            end
            @locations = @entries.map { |entry| entry[:location_hash] }
          end
        end

        # Variation model mirroring fontTools.varLib.models.VariationModel.
        class VariationModel
          attr_reader :axis_count, :locations, :supports, :sorted_indices

          # @param locations [Array<Hash<Integer, Float>>] base first
          # @param axis_count [Integer]
          def initialize(locations, axis_count:)
            @axis_count = axis_count
            @sorted_indices = sort_indices(locations)
            @locations = @sorted_indices.map { |idx| locations[idx] }
            @supports = compute_supports(@locations)
            @delta_weights = compute_delta_weights(@locations, @supports)
          end

          # Original location indices (from the input array) of the
          # variation masters, in model (sorted) order, excluding base.
          # @return [Array<Integer>]
          def master_order
            @sorted_indices[1..]
          end

          # CFF2 regions, one per variation master, in model order.
          # Each region is an Array of per-axis Hash
          # ({ start:, peak:, end: }).
          # @return [Array<Array<Hash>>]
          def regions
            @regions ||= (1...@locations.size).map do |idx|
              region_hashes(@supports[idx])
            end
          end

          # Delta weight Hashes for the variation masters in model order.
          # Keys are model master indices (0 = base, 1.. = sorted masters).
          # @return [Array<Hash<Integer, Float>>]
          def master_delta_weights
            @delta_weights[1..]
          end

          # Compute model deltas from values in model order
          # ([base, sorted master 1, ...]).
          # @param values [Array<Numeric>]
          # @return [Array<Float>]
          def deltas(values)
            out = []
            @delta_weights.each_with_index do |weights, idx|
              delta = values[idx]
              weights.each do |prev_idx, weight|
                delta -= weight == 1 ? out[prev_idx] : out[prev_idx] * weight
              end
              out << delta
            end
            out
          end

          # Region scalars at a normalized location, in region order.
          # @param location [Array<Numeric>, Hash<Integer, Numeric>]
          # @return [Array<Float>]
          def scalars(location)
            loc_hash = normalize_location(location)
            @supports[1..].map { |support| support_scalar(loc_hash, support) }
          end

          # OpenType support scalar (peak 0 means axis does not participate).
          # @param location [Hash<Integer, Float>]
          # @param support [Hash<Integer, Array(Float, Float, Float)>]
          # @return [Float]
          def support_scalar(location, support)
            scalar = 1.0
            support.each do |axis, (lower, peak, upper)|
              next if peak.zero?
              next if lower > peak || peak > upper
              next if lower < 0.0 && upper > 0.0

              value = location[axis] || 0.0
              next if value == peak
              return 0.0 if value <= lower || upper <= value

              scalar *= if value < peak
                          (value - lower) / (peak - lower)
                        else
                          (value - upper) / (peak - upper)
                        end
            end
            scalar
          end

          private

          def normalize_location(location)
            if location.is_a?(Array)
              location.each_with_index.to_h do |value, axis|
                [axis, value]
              end.reject { |_axis, value| value.to_f.zero? }
            else
              location.reject { |_axis, value| value.to_f.zero? }
            end
          end

          def sort_indices(locations)
            axis_points = {}
            locations.each do |loc|
              next unless loc.size == 1

              axis, value = loc.first
              points = (axis_points[axis] ||= [0.0])
              points << value unless points.include?(value)
            end
            locations.each_with_index.sort_by do |loc, idx|
              [location_sort_key(loc, axis_points), idx]
            end.map(&:last)
          end

          def location_sort_key(loc, axis_points)
            on_point = loc.count do |axis, value|
              axis_points[axis]&.include?(value)
            end
            ordered_axes = loc.keys.sort
            [
              loc.size,
              -on_point,
              ordered_axes,
              ordered_axes.map { |axis| sign(loc[axis]) },
              ordered_axes.map { |axis| loc[axis].abs },
            ]
          end

          def sign(value)
            return -1 if value.negative?
            return 1 if value.positive?

            0
          end

          def compute_supports(locations)
            regions = locations.map do |loc|
              loc.each_with_object({}) do |(axis, value), region|
                region[axis] = if value.positive?
                                 [0.0, value, 1.0]
                               else
                                 [-1.0, value, 0.0]
                               end
              end
            end

            (1...regions.size).each do |idx|
              region = regions[idx]
              axis_set = region.keys.sort
              regions[0...idx].each do |prev|
                next unless prev.keys.sort == axis_set
                next unless relevant_previous?(region, prev)

                split_region!(region, prev)
              end
            end
            regions
          end

          def relevant_previous?(region, prev)
            region.all? do |axis, (lower, peak, upper)|
              prev_peak = prev[axis][1]
              prev_peak == peak || (lower < prev_peak && prev_peak < upper)
            end
          end

          def split_region!(region, prev)
            best_axes = {}
            best_ratio = -1.0
            prev.each_key do |axis|
              value = prev[axis][1]
              lower, peak, upper = region[axis]
              new_lower = lower
              new_upper = upper
              if value < peak
                new_lower = value
                ratio = (value - peak) / (lower - peak)
              elsif peak < value
                new_upper = value
                ratio = (value - peak) / (upper - peak)
              else
                next
              end
              if ratio > best_ratio
                best_axes = {}
                best_ratio = ratio
              end
              if ratio == best_ratio
                best_axes[axis] = [new_lower, peak, new_upper]
              end
            end
            best_axes.each { |axis, triple| region[axis] = triple }
          end

          def compute_delta_weights(locations, supports)
            locations.each_with_index.map do |loc, idx|
              weights = {}
              supports[0...idx].each_with_index do |support, prev_idx|
                scalar = support_scalar(loc, support)
                weights[prev_idx] = scalar unless scalar.zero?
              end
              weights
            end
          end

          def region_hashes(support)
            Array.new(@axis_count) do |axis|
              triple = support[axis]
              if triple
                { start: triple[0], peak: triple[1], end: triple[2] }
              else
                { start: 0.0, peak: 0.0, end: 0.0 }
              end
            end
          end
        end
      end
    end
  end
end
