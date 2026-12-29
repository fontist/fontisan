# frozen_string_literal: true

module Fontisan
  module Variation
    module Instancing
      # Resolves GPOS/GSUB FeatureVariations for a static instance: selects the
      # first FeatureVariationRecord whose ConditionSet matches the normalized
      # location, applies its FeatureTableSubstitutions to the FeatureList and
      # drops the FeatureVariations table.
      #
      # ConditionTable format 1 (axis range) is supported. Formats 2-5 are
      # treated as non-matching.
      class FeatureVariationResolver
        include BinaryHelpers

        # @param data [String] raw GPOS or GSUB table
        # @param norm [Array<Float>] normalized coordinates (fvar order)
        def initialize(data, norm)
          @data = data
          @norm = norm
        end

        # @return [String] table with FeatureVariations materialized and removed
        def resolve
          return @data unless @data && @data.bytesize >= 14
          return @data if u16(@data, 2).zero?

          fv_offset = u32(@data, 10)
          return @data if fv_offset.zero? || fv_offset + 8 > @data.bytesize

          substitutions = select_substitutions(fv_offset)
          rebuild_layout(substitutions)
        end

        private

        def select_substitutions(fv_offset)
          count = u32(@data, fv_offset + 4)
          count.times do |i|
            record = fv_offset + 8 + (i * 8)
            condition_offset = u32(@data, record)
            substitution_offset = u32(@data, record + 4)
            matches = condition_offset.zero? ||
              condition_set_matches?(fv_offset + condition_offset)
            next unless matches
            return {} if substitution_offset.zero?

            return parse_substitution(fv_offset + substitution_offset)
          end
          {}
        end

        def condition_set_matches?(offset)
          count = u16(@data, offset)
          count.times do |i|
            condition_offset = u32(@data, offset + 2 + (i * 4))
            return false unless condition_matches?(offset + condition_offset)
          end
          true
        end

        def condition_matches?(offset)
          return false unless u16(@data, offset) == 1

          axis = u16(@data, offset + 2)
          minimum = f2dot14(@data, offset + 4)
          maximum = i16(@data, offset + 6) / 16384.0
          value = @norm[axis] || 0.0
          value >= minimum && value <= maximum
        end

        def parse_substitution(offset)
          substitution_count = u16(@data, offset + 4)
          substitutions = {}
          substitution_count.times do |i|
            record = offset + 6 + (i * 6)
            feature_index = u16(@data, record)
            alternate_offset = u32(@data, record + 2)
            substitutions[feature_index] = offset + alternate_offset
          end
          substitutions
        end

        def rebuild_layout(substitutions)
          script_offset = u16(@data, 4)
          feature_offset = u16(@data, 6)
          lookup_offset = u16(@data, 8)
          script_blob = bytes(@data, script_offset, script_list_length(script_offset))
          feature_list = build_feature_list(feature_offset, substitutions)
          tail = bytes(@data, lookup_offset, @data.bytesize - lookup_offset)
          script_pos = 10
          feature_pos = script_pos + script_blob.bytesize
          lookup_pos = feature_pos + feature_list.bytesize
          raise CorruptedTableError, "Layout table offset overflow" if lookup_pos > 0xFFFF

          out = +"".b
          out << [u16(@data, 0), 0, script_pos, feature_pos, lookup_pos].pack("nnnnn")
          out << script_blob << feature_list << tail
          out
        end

        def script_list_length(offset)
          count = u16(@data, offset)
          max_end = 2 + (count * 6)
          count.times do |i|
            script_offset = u16(@data, offset + 2 + (i * 6) + 4)
            next if script_offset.zero?

            script_abs = offset + script_offset
            default_lang = u16(@data, script_abs)
            lang_count = u16(@data, script_abs + 2)
            max_end = [max_end, script_offset + 4 + (lang_count * 6)].max
            lang_offsets = []
            lang_offsets << default_lang unless default_lang.zero?
            lang_count.times do |j|
              lang_offsets << u16(@data, script_abs + 4 + (j * 6) + 4)
            end
            lang_offsets.each do |lang_offset|
              next if lang_offset.zero?

              lang_abs = script_abs + lang_offset
              feature_count = u16(@data, lang_abs + 4)
              max_end = [max_end,
                         (lang_abs - offset) + 6 + (feature_count * 2)].max
            end
          end
          max_end
        end

        def build_feature_list(offset, substitutions)
          count = u16(@data, offset)
          has_substitutions = !substitutions.nil? && !substitutions.empty?
          entries = []
          blobs = []
          pos = 2 + (count * 6)
          count.times do |i|
            record = offset + 2 + (i * 6)
            tag = @data[record, 4]
            feature_offset = u16(@data, record + 4)
            abs = if has_substitutions && substitutions.key?(i)
                    substitutions[i]
                  else
                    offset + feature_offset
                  end
            blob = feature_table_blob(abs, tag)
            raise CorruptedTableError, "FeatureList offset overflow" if pos > 0xFFFF

            entries << [tag, pos]
            blobs << blob
            pos += blob.bytesize
          end
          out = +"".b
          out << p16(count)
          entries.each { |tag, offset_value| out << tag << p16(offset_value) }
          blobs.each { |blob| out << blob }
          out
        end

        def feature_table_blob(offset, tag)
          params_offset = u16(@data, offset)
          lookup_count = u16(@data, offset + 2)
          basic_size = 4 + (lookup_count * 2)
          return bytes(@data, offset, basic_size) if params_offset.zero?

          params_size = feature_params_length(tag, offset + params_offset)
          total = [basic_size, params_offset + params_size].max
          bytes(@data, offset, total)
        end

        def feature_params_length(tag, offset)
          name = tag.to_s.dup.force_encoding(Encoding::US_ASCII)
          case name
          when "size"
            10
          when /\Ass\d\d\z/
            4
          when /\Acv\d\d\z/
            char_count = u16(@data, offset + 12)
            14 + (char_count * 3)
          else
            0
          end
        end
      end
    end
  end
end
