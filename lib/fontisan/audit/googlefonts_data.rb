# frozen_string_literal: true

module Fontisan
  module Audit
    # The Google Fonts data lists shared by the googlefonts checks: the
    # registered OS/2 vendor IDs and the family-name compliance exceptions.
    module GooglefontsData
      DATA_DIR = File.expand_path("data", __dir__)

      def self.read_lines(name)
        File.readlines(File.join(DATA_DIR, name), chomp: true)
          .map(&:freeze)
          .freeze
      end
      private_class_method :read_lines

      def self.exceptions(name)
        read_lines(name)
          .map { |line| line.split("#", 2).first.to_s.strip.freeze }
          .reject(&:empty?)
          .freeze
      end
      private_class_method :exceptions

      VENDOR_IDS = read_lines("vendor_ids.txt").reject(&:empty?).freeze
      CAMELCASE_EXCEPTIONS = exceptions("camelcased_familyname_exceptions.txt")
      ABBREVIATION_EXCEPTIONS = exceptions("abbreviations_familyname_exceptions.txt")
    end
  end
end
