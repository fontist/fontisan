# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # One variation region in design space: per-axis start, peak and end
      # (finish) normalized coordinates. Coincides with the ItemVariationStore
      # region model (one axis triple per axis, in fvar order).
      class Region
        # F2DOT14 scale used to quantize coordinates for identity and for
        # serialized region lists.
        SCALE = 16384.0

        # @return [Array<Float>] per-axis region start values
        attr_reader :start

        # @return [Array<Float>] per-axis peak values
        attr_reader :peak

        # @return [Array<Float>] per-axis region end values
        attr_reader :finish

        # Build a region from gvar tuple data: an explicit intermediate
        # start/end tuple, or the default triangle from the default instance
        # to the peak.
        #
        # @param peak [Array<Numeric>] peak tuple
        # @param start [Array<Numeric>, nil] intermediate start tuple
        # @param finish [Array<Numeric>, nil] intermediate end tuple
        # @return [Region]
        def self.from_gvar(peak, start = nil, finish = nil)
          peak_values = Array(peak).map(&:to_f)
          if start && finish
            new(Array(start).map(&:to_f), peak_values,
                Array(finish).map(&:to_f))
          else
            new(
              peak_values.map { |value| value.negative? ? value : 0.0 },
              peak_values,
              peak_values.map { |value| value.positive? ? value : 0.0 },
            )
          end
        end

        # Build a region from a CFF2 VarStore region (array of per-axis
        # { start:, peak:, end: } hashes).
        #
        # @param axes [Array<Hash>]
        # @return [Region]
        def self.from_cff2(axes)
          new(
            axes.map { |axis| axis[:start].to_f },
            axes.map { |axis| axis[:peak].to_f },
            axes.map { |axis| axis[:end].to_f },
          )
        end

        # @param start [Array<Float>] per-axis start
        # @param peak [Array<Float>] per-axis peak
        # @param finish [Array<Float>] per-axis end
        def initialize(start, peak, finish)
          @start = start.map(&:to_f).freeze
          @peak = peak.map(&:to_f).freeze
          @finish = finish.map(&:to_f).freeze
          @key = [quantize(@start), quantize(@peak), quantize(@finish)].freeze
        end

        # @return [Integer] number of axes covered by the region
        def axis_count
          @peak.length
        end

        # Quantized identity: coordinates rounded to F2DOT14 units so regions
        # parsed from different tables deduplicate exactly.
        #
        # @return [Array<Array<Integer>>]
        def key
          @key
        end

        # Whether the region is exactly the implied default triangle of its
        # peak tuple (so gvar can encode it without an intermediate tuple).
        #
        # @return [Boolean]
        def implied?
          implied_start = @peak.map { |value| value.negative? ? value : 0.0 }
          implied_finish = @peak.map { |value| value.positive? ? value : 0.0 }
          quantize(@start) == quantize(implied_start) &&
            quantize(@finish) == quantize(implied_finish)
        end

        # Variation scalar (0.0..1.0) of this region at normalized
        # coordinates. Matches the ItemVariationStore region evaluation.
        #
        # @param coordinates [Array<Float>] normalized coordinates per axis
        # @return [Float]
        def scalar(coordinates)
          scalar = 1.0
          @peak.each_with_index do |peak, index|
            next if peak.zero?

            coord = coordinates[index] || 0.0
            next if coord == peak

            low = @start[index]
            high = @finish[index]
            return 0.0 if low > peak || peak > high
            return 0.0 if low.negative? && high.positive?
            return 0.0 if coord < low || coord > high

            scalar *= if coord < peak
                        denominator = peak - low
                        denominator.zero? ? 0.0 : (coord - low) / denominator
                      else
                        denominator = high - peak
                        denominator.zero? ? 0.0 : (high - coord) / denominator
                      end
            return 0.0 if scalar.zero?
          end
          scalar
        end

        # Serialized CFF2 VarStore shape: per-axis hashes.
        #
        # @return [Array<Hash>]
        def to_cff2_axes
          Array.new(axis_count) do |index|
            { start: @start[index], peak: @peak[index], end: @finish[index] }
          end
        end

        # Serialized region list shape: per-axis [start, peak, end].
        #
        # @return [Array<Array<Float>>]
        def to_axis_triples
          Array.new(axis_count) do |index|
            [@start[index], @peak[index], @finish[index]]
          end
        end

        # Equality by quantized identity.
        def ==(other)
          other.is_a?(Region) && other.key == key
        end
        alias eql? ==

        # Hash by quantized identity.
        def hash
          key.hash
        end

        # Quantize floats to F2DOT14 integer units.
        #
        # @param values [Array<Float>]
        # @return [Array<Integer>]
        def quantize(values)
          values.map { |value| (value * SCALE).round }
        end
        private :quantize
      end

      # Ordered, deduplicated collection of variation regions.
      class RegionSet
        # @return [Integer] number of axes each region covers
        attr_reader :axis_count

        # @param axis_count [Integer]
        # @param regions [Array<Region>]
        def initialize(axis_count:, regions: [])
          @axis_count = axis_count
          @regions = []
          @index_by_key = {}
          regions.each { |region| add(region) }
        end

        # Build a RegionSet from a CFF2 VarStore region list.
        #
        # @param cff2_regions [Array<Array<Hash>>]
        # @return [RegionSet]
        def self.from_cff2(cff2_regions)
          regions = Array(cff2_regions).map { |axes| Region.from_cff2(axes) }
          axis_count = regions.first&.axis_count || 0
          new(axis_count: axis_count, regions: regions)
        end

        # Add a region if absent.
        #
        # @param region [Region]
        # @return [Integer] region index
        def add(region)
          existing = @index_by_key[region.key]
          return existing if existing

          index = @regions.length
          @regions << region
          @index_by_key[region.key] = index
          index
        end

        # Look up a region index.
        #
        # @param region [Region]
        # @return [Integer, nil]
        def index_of(region)
          @index_by_key[region.key]
        end

        # @param index [Integer]
        # @return [Region, nil]
        def [](index)
          @regions[index]
        end

        # @return [Array<Region>]
        def regions
          @regions.dup
        end

        # @return [Integer]
        def size
          @regions.length
        end

        # Build a subset containing the regions at +indices+ (in that order).
        #
        # @param indices [Array<Integer>]
        # @return [RegionSet]
        def subset(indices)
          self.class.new(
            axis_count: @axis_count,
            regions: indices.map { |index| @regions[index] },
          )
        end

        # Build a new set of regions whose order is given by +order+.
        #
        # @param order [Array<Region>]
        # @return [RegionSet]
        def with_order(order)
          self.class.new(axis_count: @axis_count, regions: order)
        end

        # Scalar of region +index+ at normalized coordinates.
        #
        # @param index [Integer]
        # @param coordinates [Array<Float>]
        # @return [Float]
        def scalar(index, coordinates)
          region = @regions[index]
          region ? region.scalar(coordinates) : 0.0
        end

        # All region scalars at normalized coordinates.
        #
        # @param coordinates [Array<Float>]
        # @return [Array<Float>]
        def scalars(coordinates)
          @regions.map { |region| region.scalar(coordinates) }
        end
      end
    end
  end
end
