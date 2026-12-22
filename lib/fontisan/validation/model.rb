# frozen_string_literal: true

module Fontisan
  module Validation
    # Model-path resolution: `table.field` read from the typed table model
    # (`Tables::*`). Mirrors `crates/fontisan/src/validation/model.rs`: the
    # same tables and fields, the same nil for a field absent for this table
    # version, and the same ArgumentError for an unknown table or field.
    module Model
      KNOWN_FIELDS = Fontisan::RactorSupport.shareable({
                                                         "head" => %w[
                                                           version_raw magic_number units_per_em x_min y_min x_max y_max
                                                           index_to_loc_format glyph_data_format
                                                         ],
                                                         "hhea" => %w[
                                                           version_raw ascent descent line_gap advance_width_max x_max_extent
                                                           number_of_h_metrics
                                                         ],
                                                         "maxp" => %w[
                                                           version_raw num_glyphs max_points max_contours max_composite_points
                                                           max_composite_contours max_zones max_twilight_points max_storage
                                                           max_function_defs max_instruction_defs max_stack_elements
                                                           max_size_of_instructions max_component_elements max_component_depth
                                                         ],
                                                         "OS/2" => %w[
                                                           version x_avg_char_width us_weight_class us_width_class fs_type
                                                           s_family_class panose ul_unicode_range1 ul_unicode_range2
                                                           ul_unicode_range3 ul_unicode_range4 ach_vend_id fs_selection
                                                           us_first_char_index us_last_char_index s_typo_ascender
                                                           s_typo_descender s_typo_line_gap us_win_ascent us_win_descent
                                                           ul_code_page_range1 ul_code_page_range2 sx_height s_cap_height
                                                           us_default_char us_break_char us_max_context
                                                           us_lower_optical_point_size us_upper_optical_point_size
                                                         ],
                                                         "post" => %w[
                                                           version_raw italic_angle_raw underline_position underline_thickness
                                                           is_fixed_pitch num_glyphs_v2
                                                         ],
                                                         "name" => %w[format record_count string_offset],
                                                         "cmap" => %w[version num_tables],
                                                       })

      MAXP_V1_FIELDS = %w[
        max_points max_contours max_composite_points max_composite_contours
        max_zones max_twilight_points max_storage max_function_defs
        max_instruction_defs max_stack_elements max_size_of_instructions
        max_component_elements max_component_depth
      ].freeze
      OS2_V1_FIELDS = %w[ul_code_page_range1 ul_code_page_range2].freeze
      OS2_V2_FIELDS = %w[
        sx_height s_cap_height us_default_char us_break_char us_max_context
      ].freeze
      OS2_V5_FIELDS = %w[
        us_lower_optical_point_size us_upper_optical_point_size
      ].freeze

      module_function

      # The value of `table.field` on the typed model.
      #
      # @return [Integer, Array<Integer>, nil] nil when the table is absent or
      #   the field does not exist for this table version
      # @raise [ArgumentError] for an unknown table or field
      def table_field(font, table, field)
        fields = KNOWN_FIELDS[table]
        raise ArgumentError, "unknown model table #{table}" unless fields

        unless fields.include?(field)
          raise ArgumentError, "unknown model field #{table}.#{field}"
        end
        return nil unless font.has_table?(table)

        record = font.table(table)
        return nil if record.nil?
        return nil unless field_present?(table, record, field)

        normalize(record.public_send(field))
      end

      # Whether `field` exists on `record` for this table version (the same
      # version conditions as the Rust model's Option fields).
      def field_present?(table, record, field)
        case table
        when "maxp"
          return record.version_raw == 0x00010000 if MAXP_V1_FIELDS.include?(field)
        when "OS/2"
          return record.version >= 1 if OS2_V1_FIELDS.include?(field)
          return record.version >= 2 if OS2_V2_FIELDS.include?(field)
          return record.version >= 5 if OS2_V5_FIELDS.include?(field)
        when "post"
          return record.version_raw == 0x00020000 if field == "num_glyphs_v2"
        end
        true
      end

      def normalize(value)
        case value
        when nil then nil
        when BinData::String then value.to_s.bytes
        when BinData::BasePrimitive then value.to_i
        when BinData::Array then value.to_a.map { |v| normalize(v) }
        when Integer then value
        when String then value.bytes
        else value
        end
      end
    end
  end
end
