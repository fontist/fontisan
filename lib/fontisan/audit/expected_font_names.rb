# frozen_string_literal: true

module Fontisan
  module Audit
    # Computes the name table Fontspector expects for a font and reports the
    # best English-or-first value for each queried name ID.
    #
    # Port of the name-table rewriting in google-fonts-axisregistry 0.6.0
    # (`build_name_table`, plus the name pruning of `build_fvar_instances`) as
    # used by Fontspector's `googlefonts/font_names` check
    # (`build_expected_font`).
    module ExpectedFontNames
      STATIC_STYLE_NAMES = [
        "Thin", "ExtraLight", "Light", "Regular", "Medium", "SemiBold",
        "Bold", "ExtraBold", "Black", "Thin Italic", "ExtraLight Italic",
        "Light Italic", "Italic", "Medium Italic", "SemiBold Italic",
        "Bold Italic", "ExtraBold Italic", "Black Italic"
      ].freeze

      # One name table record as the rewriting sees it.
      Record = Struct.new(:platform_id, :encoding_id, :language_id, :name_id,
                          :string)

      module_function

      # The font's name records (undecodable strings read as empty); [] when
      # the font has no name table.
      def name_records(font)
        name = font.has_table?("name") ? font.table("name") : nil
        return [] unless name

        name.decode_all_strings
        name.name_records.map do |rec|
          Record.new(rec.platform_id, rec.encoding_id, rec.language_id,
                     rec.name_id, rec.string.to_s)
        end
      end

      # English-or-first lookup across +ids+ (WWS, typographic, then plain).
      def best_name(records, ids)
        ids.each do |name_id|
          value = FontFacts.english_or_first(
            records.select { |rec| rec.name_id == name_id },
          )
          return value unless value.nil?
        end
        nil
      end

      # The expected best name for each queried name ID (1, 2, 4, 6, 16, 17).
      def build(font, records = nil)
        records ||= name_records(font)
        family = best_name(records, [21, 16, 1])
        subfamily = best_name(records, [22, 17, 2])
        family_name = family || "Unknown"
        subfamily_name = subfamily || "Regular"
        expected = records.map(&:dup)
        if font.has_table?("fvar")
          axes = font_axes(font)
          style_name = vf_style_name(family_name, subfamily_name, axes)
          build_static_name_table(expected, family_name, style_name)
          remove_fvar_instance_records(expected, font)
        else
          family_v1, style_v1 = static_v1_names(family_name, subfamily_name)
          build_static_name_table(expected, family_v1, style_v1)
        end
        expected.sort_by! do |rec|
          [rec.platform_id, rec.encoding_id, rec.language_id, rec.name_id,
           rec.string]
        end
        [1, 2, 4, 6, 16, 17].to_h do |name_id|
          [name_id, best_name(expected, [name_id])]
        end
      end

      # A Markdown table like tabled's `Style::markdown()` (left aligned,
      # one-space padding, character widths).
      def markdown_table(rows)
        widths = rows.first.each_index.map do |i|
          rows.map { |row| row[i].length }.max
        end
        format_row = lambda do |cells|
          cells.each_with_index.map do |cell, i|
            " #{cell}#{' ' * (widths[i] - cell.length + 1)}|"
          end.join.then { |body| "|#{body}" }
        end
        lines = [format_row.call(rows.first)]
        lines << "|#{widths.map { |width| '-' * (width + 2) }.join('|')}|"
        rows.drop(1).each { |row| lines << format_row.call(row) }
        lines.join("\n")
      end

      def font_axes(font)
        fvar = font.has_table?("fvar") ? font.table("fvar") : nil
        return [] unless fvar

        fvar.axes.map do |axis|
          AxisRegistry::FontAxis.new(
            tag: axis.axis_tag.to_s,
            default: axis.default_value,
          )
        end
      end
      private_class_method :font_axes

      def static_v1_names(family_name, style_name)
        v1_tokens, non_weight = style_name.split.partition do |token|
          STATIC_STYLE_NAMES.include?(token)
        end
        new_family = []
        family_name.split.each do |token|
          next if non_weight.include?(token) || new_family.include?(token)

          new_family << token
        end
        new_family.concat(non_weight)
        style = v1_tokens.join(" ").gsub("Regular Italic", "Italic").strip
        style = "Regular" if style.empty?
        [new_family.join(" "), style]
      end
      private_class_method :static_v1_names

      def vf_style_name(family_name, subfamily_name, axes)
        particles = AxisRegistry.name_particles(axes)
        relevant = AxisRegistry::AXIS_ORDER.filter_map do |tag|
          particle = particles[tag]
          particle[:name] if particle && !particle[:elided]
        end
        family_tokens = family_name.split
        font_styles = AxisRegistry.name_table_fallbacks(
          family_name, subfamily_name, axes
        ).map { |_tag, fallback| fallback.name }
          .reject { |name| family_tokens.include?(name) }
          .reject { |name| relevant.include?(name) }
        relevant.concat(font_styles)
        relevant.join(" ").gsub("Regular Italic", "Italic")
      end
      private_class_method :vf_style_name

      # rubocop:disable Metrics/MethodLength, Metrics/AbcSize
      # -- one branch per naming case in the axisregistry rewrite.
      def build_static_name_table(records, family_name, style_name)
        full_name = "#{family_name} #{style_name}"
        ps_name = "#{family_name}-#{style_name}".delete(" ")
        if ["Italic", "Bold Italic", "Bold", "Regular"].include?(style_name)
          rewrite_or_insert(records, 1, family_name)
          rewrite_or_insert(records, 2, style_name)
          rewrite_or_insert(records, 4, full_name)
          rewrite_or_insert(records, 6, ps_name)
          removable = [16, 17, 21, 22]
        else
          style_tokens = style_name.split
          family_tokens = family_name.split
          additional = style_tokens.reject do |token|
            token == "Regular" || token == "Italic" ||
              family_tokens.include?(token)
          end
          new_family_name = (family_tokens + additional).join(" ")
          new_style_name = style_tokens.include?("Italic") ? "Italic" : "Regular"
          rewrite_or_insert(records, 1, new_family_name)
          rewrite_or_insert(records, 2, new_style_name)
          rewrite_or_insert(records, 4, full_name)
          rewrite_or_insert(records, 6, ps_name)
          rewrite_or_insert(records, 16, family_name)
          rewrite_or_insert(records, 17, style_name)
          removable = [21, 22]
        end
        removable.each do |name_id|
          index = records.index do |rec|
            rec.name_id == name_id && rec.platform_id == 3 &&
              rec.encoding_id == 1 && rec.language_id == 0x0409
          end
          records.delete_at(index) if index
        end
        records
      end
      # rubocop:enable Metrics/MethodLength, Metrics/AbcSize

      def rewrite_or_insert(records, name_id, string)
        existing = records.find do |rec|
          rec.name_id == name_id && rec.platform_id == 3 &&
            rec.encoding_id == 1 && rec.language_id == 0x0409
        end
        if existing
          existing.string = string
        else
          records << Record.new(3, 1, 0x0409, name_id, string)
        end
      end
      private_class_method :rewrite_or_insert

      def remove_fvar_instance_records(records, font)
        fvar = font.has_table?("fvar") ? font.table("fvar") : nil
        return unless fvar

        stat_ids = stat_name_ids(font)
        fvar.instances.each do |instance|
          prune_instance_records(records, instance, stat_ids)
        end
      end
      private_class_method :remove_fvar_instance_records

      def prune_instance_records(records, instance, stat_ids)
        name_id = instance[:name_id]
        if name_id != 2 && name_id != 17 && !stat_ids.include?(name_id)
          records.reject! { |rec| rec.name_id == name_id }
        end
        ps_name_id = instance[:postscript_name_id]
        return unless ps_name_id && ps_name_id != 6

        records.reject! { |rec| rec.name_id == ps_name_id }
      end
      private_class_method :prune_instance_records

      def stat_name_ids(font)
        return [] unless font.has_table?("STAT")

        data = font.table_data("STAT")
        return [] unless data

        StatTable.axes(data).map(&:name_id) +
          StatTable.axis_values(data).map(&:value_name_id)
      end
      private_class_method :stat_name_ids
    end
  end
end
