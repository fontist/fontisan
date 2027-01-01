# frozen_string_literal: true

module Fontisan
  module Tables
    # Parser for the 'BASE' (Baseline) table
    #
    # The BASE table defines baseline values for different scripts and
    # languages. The ideographic em box (`idtp`/`ideo`) and the ideographic
    # character face box (`icft`/`icfb`) live on its horizontal axis.
    #
    # Reference: OpenType specification, BASE table
    # https://learn.microsoft.com/en-us/typography/opentype/spec/base
    #
    # @example Reading baseline coordinates
    #   base = Fontisan::Tables::Base.read(data)
    #   base.coordinates_for("ideo", "idtp") # => [-120, 880]
    class Base < Binary::BaseRecord
      extend Registered

      register_tag "BASE"

      uint16 :major_version
      uint16 :minor_version
      uint16 :horiz_axis_offset
      uint16 :vert_axis_offset

      # Get version as a float
      #
      # @return [Float] Version number (typically 1.0)
      def version
        major_version + (minor_version / 10.0)
      end

      # The (bottom, top) coordinates of the named baselines on the horizontal
      # axis, in font units.
      #
      # The script values are taken from the Han script first, then Kana, then
      # the default script, then the first script that carries either value, as
      # fontisan-rs and DesignCraft read them.
      #
      # @param bottom_tag [String] baseline tag for the bottom value ("ideo", "icfb")
      # @param top_tag [String] baseline tag for the top value ("idtp", "icft")
      # @return [Array(Integer, Integer), nil] [bottom, top] with nil for a
      #   missing value, or nil when the table has neither baseline
      def coordinates_for(bottom_tag, top_tag)
        axis = horizontal_axis
        return nil unless axis

        return nil unless axis[:tags].include?(bottom_tag) || axis[:tags].include?(top_tag)

        ranked_scripts(axis[:scripts]).each do |script|
          values = script[:values]
          next unless values

          bottom = values[bottom_tag]
          top = values[top_tag]
          return [bottom, top] if bottom || top
        end
        nil
      end

      # The baseline tags of the horizontal axis.
      #
      # @return [Array<String>]
      def baseline_tags
        horizontal_axis&.fetch(:tags, nil) || []
      end

      private

      # The parsed horizontal axis: {tags: [...], scripts: [{tag:, values: {tag => coord}}]}.
      def horizontal_axis
        return @horizontal_axis if defined?(@horizontal_axis)

        @horizontal_axis = parse_horizontal_axis
      end

      def parse_horizontal_axis
        return nil if horiz_axis_offset.zero?

        data = raw_data.to_s.b
        axis_at = horiz_axis_offset.to_i
        axis = data.byteslice(axis_at..)
        return nil unless axis && axis.bytesize >= 4

        tag_list_offset, script_list_offset = axis.byteslice(0, 4).unpack("nn")
        tags = parse_tag_list(axis, tag_list_offset)
        scripts = parse_script_list(axis, script_list_offset, tags)
        { tags: tags, scripts: scripts }
      end

      def parse_tag_list(axis, offset)
        return [] if offset.zero?

        list = axis.byteslice(offset.to_i..)
        return [] unless list && list.bytesize >= 2

        count = list.byteslice(0, 2).unpack1("n")
        out = []
        count.times do |i|
          raw = list.byteslice(2 + (i * 4), 4)
          break if raw.nil? || raw.bytesize < 4

          out << raw.force_encoding("UTF-8")
        end
        out
      end

      def parse_script_list(axis, offset, tags)
        return [] if offset.zero?

        list = axis.byteslice(offset.to_i..)
        return [] unless list && list.bytesize >= 2

        count = list.byteslice(0, 2).unpack1("n")
        out = []
        count.times do |i|
          record = list.byteslice(2 + (i * 6), 6)
          break if record.nil? || record.bytesize < 6

          tag = record.byteslice(0, 4).force_encoding("UTF-8")
          script_offset = record.byteslice(4, 2).unpack1("n")
          script = list.byteslice(script_offset.to_i..)
          out << { tag: tag, values: parse_base_values(script, tags) }
        end
        out
      end

      # BaseScript -> BaseValues -> baseline tag => coordinate.
      def parse_base_values(script, tags)
        return nil unless script && script.bytesize >= 6

        base_values_offset = script.byteslice(0, 2).unpack1("n")
        return nil if base_values_offset.zero?

        values = script.byteslice(base_values_offset.to_i..)
        return nil unless values && values.bytesize >= 4

        _default_index, coord_count = values.byteslice(0, 4).unpack("nn")
        out = {}
        [coord_count.to_i, tags.length].min.times do |i|
          offset = values.byteslice(4 + (i * 2), 2)&.unpack1("n")
          coordinate = base_coord(values, offset)
          out[tags[i]] = coordinate unless coordinate.nil?
        end
        out
      end

      def base_coord(values, offset)
        return nil if offset.nil? || offset.zero? || offset >= values.bytesize

        base_coord = values.byteslice(offset.to_i..)
        return nil unless base_coord && base_coord.bytesize >= 4

        format, coordinate = base_coord.byteslice(0, 4).unpack("ns>")
        return nil unless [1, 2, 3].include?(format)

        coordinate
      end

      # Han first, then Kana, then the default script, then record order.
      def ranked_scripts(scripts)
        rank = lambda do |tag|
          case tag
          when "hani" then 0
          when "kana" then 1
          when "DFLT" then 2
          else 3
          end
        end
        scripts.each_with_index
          .sort_by { |script, index| [rank.call(script[:tag]), index] }
          .map { |script, _| script }
      end
    end
  end
end
