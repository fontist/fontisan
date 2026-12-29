# frozen_string_literal: true

module Fontisan
  module Variation
    module Conversion
      # One blended coordinate: an integer default value plus one integer
      # delta per variation region.
      #
      # CFF2 blend operands and gvar tuple deltas are both linear in the
      # region scalars, so a coordinate can be evaluated at any location as
      # base + Σ(delta_r × scalar_r).
      class BlendedNumber
        # @return [Integer] default (base) value
        attr_reader :base

        # @return [Array<Integer>] per-region delta values
        attr_reader :deltas

        # Round a base float and per-region master floats into a blended
        # number: the base is rounded once; each region delta is the rounded
        # master value minus the rounded base.
        #
        # @param base_value [Float] default value
        # @param master_values [Array<Float>] value at each region peak
        # @return [BlendedNumber]
        def self.from_masters(base_value, master_values)
          base = base_value.round
          deltas = master_values.map { |master| master.round - base }
          new(base, deltas)
        end

        # @param base [Integer]
        # @param deltas [Array<Integer>]
        def initialize(base, deltas)
          @base = base
          @deltas = Array(deltas).map(&:to_i).freeze
        end

        # Subtract another blended number (relative offsets in CharStrings).
        #
        # @param other [BlendedNumber]
        # @return [BlendedNumber]
        def subtract(other)
          result = if @deltas.length >= other.deltas.length
                     @deltas.each_with_index.map do |delta, index|
                       delta - (other.deltas[index] || 0)
                     end
                   else
                     other.deltas.each_with_index.map do |delta, index|
                       (@deltas[index] || 0) - delta
                     end
                   end
          self.class.new(@base - other.base, result)
        end

        # @return [Boolean] true when every region delta is zero
        def zero_deltas?
          @deltas.all?(&:zero?)
        end

        # @return [BlendedNumber] the default value with zero deltas
        def self.zero(region_count)
          new(0, Array.new(region_count, 0)).freeze
        end

        # Equality for round-trip comparisons.
        def ==(other)
          other.is_a?(BlendedNumber) && other.base == base &&
            other.deltas == deltas
        end
        alias eql? ==

        def hash
          [base, deltas].hash
        end
      end
    end
  end
end
