# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Scalar weight of one tuple variation at a normalized location, shared
      # by gvar and cvar tuple stores.
      module TupleScalar
        module_function

        # @param peak [Array<Float>] peak tuple coordinates
        # @param start [Array<Float>, nil] intermediate start tuple
        # @param finish [Array<Float>, nil] intermediate end tuple
        # @param norm [Array<Float>] normalized coordinates (fvar order)
        # @return [Float] scalar in 0..1
        def scalar(peak, start, finish, norm)
          value = 1.0
          peak.each_with_index do |p, i|
            next if p.zero?

            v = norm[i] || 0.0
            next if v == p

            lo, hi = if start
                       [start[i], finish[i]]
                     else
                       [0.0, p].minmax
                     end
            next if lo > p || p > hi || (lo.negative? && hi.positive?)
            return 0.0 if v <= lo || hi <= v

            value *= v < p ? (v - lo) / (p - lo) : (hi - v) / (hi - p)
          end
          value
        end
      end
    end
  end
end
