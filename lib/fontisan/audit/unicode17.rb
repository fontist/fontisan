# frozen_string_literal: true

module Fontisan
  module Audit
    # Fixed Unicode 17.0 case data (General_Category Lu/Ll and single-character
    # case mappings) for the Fontspector checks that must not depend on the
    # host Ruby's Unicode version. Generated from Ruby 4.0.0's Unicode 17.0
    # tables; mirrors unicode17.rs in fontisan-rs.
    module Unicode17
      DATA_PATH = File.expand_path("data/unicode17.tsv", __dir__)

      def self.load_tables
        lu = []
        ll = []
        swap = {}
        File.readlines(DATA_PATH, chomp: true).each do |line|
          next if line.empty? || line.start_with?("#")

          kind, lo, hi = line.split("\t", 3)
          case kind
          when "LU" then lu << [lo.to_i(16), hi.to_i(16)]
          when "LL" then ll << [lo.to_i(16), hi.to_i(16)]
          when "SWAP" then swap[lo.to_i(16)] = hi.to_i(16)
          end
        end
        [lu.freeze, ll.freeze, swap.freeze].freeze
      end
      private_class_method :load_tables

      TABLES = Fontisan::RactorSupport.shareable(load_tables)
      LU = TABLES[0]
      LL = TABLES[1]
      CASE_SWAP = TABLES[2]

      module_function

      # Whether +cp+ is in the sorted inclusive +ranges+.
      def in_ranges?(ranges, cp)
        low = 0
        high = ranges.length - 1
        while low <= high
          mid = (low + high) >> 1
          lo, hi = ranges[mid]
          if cp < lo
            high = mid - 1
          elsif cp > hi
            low = mid + 1
          else
            return true
          end
        end
        false
      end

      # Whether +cp+ is General_Category Lu.
      def upper_letter?(cp)
        in_ranges?(LU, cp)
      end

      # Whether +cp+ is General_Category Ll.
      def lower_letter?(cp)
        in_ranges?(LL, cp)
      end

      # The single-character Unicode 17 case swap for +cp+, or nil when the
      # character has no single-character counterpart.
      def swap_case(cp)
        CASE_SWAP[cp]
      end
    end
  end
end
