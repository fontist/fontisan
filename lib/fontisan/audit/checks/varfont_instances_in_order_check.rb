# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # fvar named instances must be in ascending order of weight within
      # each group sharing the other axis values.
      #
      # Port of Fontspector's `varfont/instances_in_order` check.
      class VarfontInstancesInOrderCheck < Check
        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = font.table("fvar")
          return [] unless fvar

          tags = fvar.axes.map { |axis| axis.axis_tag.to_s }
          return [] unless tags.include?("wght")

          coords = fvar.instances.map do |instance|
            tags.zip(Array(instance[:coordinates])).to_h
          end
          problems = []
          sublists(coords).each do |sublist|
            wghts = sublist.map { |c| c["wght"] }.compact
            next if wghts == wghts.sort

            list = sublist.map do |c|
              c.map { |k, v| "#{k}=#{format_number(v)}" }.join(", ")
            end
            problems << issue(severity: :error,
                              message: "The fvar table instances are not in " \
                                       "ascending order of weight:\n" +
                                       list.map { |l| "- #{l}" }.join("\n"),
                              location: "fvar.instances")
          end
          problems
        end

        # Partition into sub-lists by the non-weight coordinates.
        def self.sublists(coords)
          sublists = []
          last_non_wght = nil
          coords.each do |coord|
            non_wght = coord.except("wght")
            if sublists.empty? || non_wght != last_non_wght
              sublists << []
              last_non_wght = non_wght
            end
            sublists.last << coord
          end
          sublists
        end
        private_class_method :sublists

        def self.format_number(value)
          return value.to_s unless value.is_a?(Float)

          value == value.to_i ? value.to_i.to_s : value.to_s
        end
        private_class_method :format_number

        def self.code
          :"varfont/instances_in_order"
        end
      end
    end
  end
end
