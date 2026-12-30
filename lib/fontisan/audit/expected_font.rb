# frozen_string_literal: true

module Fontisan
  module Audit
    # The "expected font" Fontspector's Google Fonts checks build with the
    # google-fonts-axisregistry crate (`build_name_table`,
    # `build_fvar_instances`, `build_stat`): the naming, instance and STAT
    # values a font conforming to the Google Fonts specifications would have.
    #
    # Only the parts those checks read are modelled: the rewritten name table's
    # best family/subfamily names, the expected OS/2 weight class, the
    # expected named instances and the expected STAT axis values.
    module ExpectedFont
      NameRec = Struct.new(:platform_id, :encoding_id, :language_id, :name_id, :string)
      Axis = Struct.new(:tag, :min_value, :max_value, :default_value, :name_id)
      Instance = Struct.new(:name, :coords)
      SimpleAxisValue = Struct.new(:flags, :value, :linked_value)

      # fontspector's `stat_axis_values` only compares these axes.
      AXES_TO_CHECK = %w[CASL CRSV FILL FLAR MONO SOFT VOLM wdth wght WONK].freeze

      GF_STATIC_STYLES = [
        ["Thin", 100], ["ExtraLight", 200], ["Light", 300], ["Regular", 400],
        ["Medium", 500], ["SemiBold", 600], ["Bold", 700], ["ExtraBold", 800],
        ["Black", 900], ["Thin Italic", 100], ["ExtraLight Italic", 200],
        ["Light Italic", 300], ["Italic", 400], ["Medium Italic", 500],
        ["SemiBold Italic", 600], ["Bold Italic", 700],
        ["ExtraBold Italic", 800], ["Black Italic", 900]
      ].freeze
      GF_STATIC_SORTED = GF_STATIC_STYLES
        .each_with_index.sort_by { |(name, _weight), index| [-name.length, index] }
        .map(&:first).freeze

      # A decoded name table model: records decode to strings and can be
      # rewritten by the registry pipeline.
      class NameTable
        attr_reader :records

        def initialize(records)
          @records = records
        end

        def self.from_font(font)
          name = FontStyle.table(font, "name")
          return new([]) unless name

          name.decode_all_strings
          records = name.name_records.filter_map do |rec|
            string = rec.string
            next if string.nil?

            NameRec.new(
              rec.platform_id.to_i, rec.encoding_id.to_i,
              rec.language_id.to_i, rec.name_id.to_i, string
            )
          end
          new(records)
        end

        def clone
          NameTable.new(@records.map(&:dup))
        end

        def rewrite_or_insert(name_id, string)
          existing = @records.find do |rec|
            rec.name_id == name_id && rec.platform_id == 3 &&
              rec.encoding_id == 1 && rec.language_id == 0x409
          end
          if existing
            existing.string = string
          else
            @records << NameRec.new(3, 1, 0x409, name_id, string)
          end
        end

        def add_name(string)
          existing = @records.find do |rec|
            rec.platform_id == 3 && rec.encoding_id == 1 &&
              rec.language_id == 0x409 && rec.string == string
          end
          return existing.name_id if existing

          used = {}
          @records.each { |rec| used[rec.name_id] = true }
          id = 256
          id += 1 while used[id]
          @records << NameRec.new(3, 1, 0x409, id, string)
          id
        end
        alias find_or_add_name add_name

        def localized_strings(name_id)
          @records.select { |rec| rec.name_id == name_id }.map(&:string)
        end

        def english_or_first(name_id)
          best = nil
          best_rank = -1
          index = 0
          @records.each do |rec|
            next unless rec.name_id == name_id

            return rec.string if rec.platform_id == 3 && rec.language_id == 0x409

            rank = FontStyle.language_rank(rec.platform_id, rec.language_id, index.zero?)
            index += 1
            next if rank.nil?

            next unless rank > best_rank

            best_rank = rank
            best = rec.string
          end
          best
        end

        def best_name(name_ids)
          name_ids.each do |name_id|
            value = english_or_first(name_id)
            return value unless value.nil?
          end
          nil
        end

        def best_familyname
          best_name([21, 16, 1])
        end

        def best_subfamilyname
          best_name([22, 17, 2])
        end

        def localized_first(name_id)
          @records.find { |rec| rec.name_id == name_id }&.string
        end
      end

      Result = Struct.new(:name_table, :family_name, :subfamily_name, :weight_class)

      module_function

      def gf_static_weight(style_name)
        hit = GF_STATIC_SORTED.find { |name, _weight| style_name.to_s.include?(name) }
        hit ? hit[1] : nil
      end

      # The fvar axes as FontAxis-like records with f32 values.
      def font_axes(font)
        fvar = font.has_table?("fvar") ? font.table("fvar") : nil
        return [] unless fvar

        fvar.axes.map do |axis|
          Axis.new(
            axis.axis_tag.to_s,
            FontspectorUtil.fixed_f32(axis.min_value_raw),
            FontspectorUtil.fixed_f32(axis.max_value_raw),
            FontspectorUtil.fixed_f32(axis.default_value_raw),
            axis.axis_name_id.to_i,
          )
        end
      end

      # `build_name_table(font, None, None, &[], None)` for the parts the
      # checks read.
      def build_name_table(font)
        original = NameTable.from_font(font)
        family_name = original.best_familyname || "Unknown"
        style_name = original.best_subfamilyname || "Regular"
        axes = font_axes(font)
        name_table =
          if font.has_table?("fvar")
            build_vf_name_table(font, original, family_name, axes)
          else
            build_static_name_table_v1(font, original, family_name, style_name)
          end
        weight = gf_static_weight(style_name)
        if weight.nil?
          os2 = FontStyle.table(font, "OS/2")
          weight = os2 ? os2.us_weight_class.to_i : nil
        end
        Result.new(name_table, name_table.best_familyname,
                   name_table.best_subfamilyname, weight)
      end

      def build_vf_name_table(font, original, family_name, axes)
        style = vf_style_name(font, original, family_name, axes)
        build_static_name_table(original, family_name, style)
      end

      def vf_style_name(_font, original, family_name, axes)
        particles = AxisRegistry.name_particles(axes)
        relevant = []
        AxisRegistry.axis_order.each do |tag|
          particle = particles[tag]
          next unless particle
          next if particle.elided

          relevant << particle.name if particle.name
        end
        family_tokens = family_name.split
        subfamily = original.best_subfamilyname || "Regular"
        AxisRegistry.name_table_fallbacks(family_name, subfamily, axes).map(&:last).each do |fallback|
          name = fallback.name
          next if family_tokens.include?(name) || relevant.include?(name)

          relevant << name
        end
        relevant.join(" ").gsub("Regular Italic", "Italic")
      end

      def build_static_name_table_v1(_font, original, family_name, style_name)
        v1_tokens, non_weight = style_name.split.partition do |token|
          GF_STATIC_STYLES.any? { |name, _weight| name == token }
        end
        new_family = []
        family_name.split.each do |token|
          next if non_weight.include?(token) || new_family.include?(token)

          new_family << token
        end
        new_family.concat(non_weight)
        tokens = v1_tokens.join(" ").gsub("Regular Italic", "Italic").strip
        tokens = "Regular" if tokens.empty?
        build_static_name_table(original, new_family.join(" "), tokens)
      end

      def build_static_name_table(original, family_name, style_name)
        table = original.clone
        table.records.reject! { |rec| rec.platform_id == 1 }
        full_name = "#{family_name} #{style_name}"
        ps_name = "#{family_name}-#{style_name}".delete(" ")
        if ["Italic", "Bold Italic", "Bold", "Regular"].include?(style_name)
          table.rewrite_or_insert(1, family_name)
          table.rewrite_or_insert(2, style_name)
          table.rewrite_or_insert(4, full_name)
          table.rewrite_or_insert(6, ps_name)
          removed_ids = [16, 17, 21, 22]
        else
          style_tokens = style_name.split
          family_tokens = family_name.split
          italic = style_tokens.include?("Italic")
          additional = style_tokens.reject do |token|
            token == "Regular" || token == "Italic" || family_tokens.include?(token)
          end
          new_family = (family_tokens + additional).join(" ")
          new_style = italic ? "Italic" : "Regular"
          table.rewrite_or_insert(1, new_family)
          table.rewrite_or_insert(2, new_style)
          table.rewrite_or_insert(4, full_name)
          table.rewrite_or_insert(6, ps_name)
          table.rewrite_or_insert(16, family_name)
          table.rewrite_or_insert(17, style_name)
          removed_ids = [21, 22]
        end
        to_delete = []
        removed_ids.each do |name_id|
          index = table.records.index do |rec|
            rec.name_id == name_id && rec.platform_id == 3 &&
              rec.encoding_id == 1 && rec.language_id == 0x409
          end
          to_delete << index if index
        end
        to_delete.sort.reverse_each { |index| table.records.delete_at(index) }
        table
      end

      # `build_fvar_instances(font, None)`: expected named instances in order.
      def build_fvar_instances(name_table, axes)
        style_name = name_table.best_subfamilyname || "Regular"
        particles = AxisRegistry.name_particles(axes)
        axis_defaults = {}
        particles.each { |tag, particle| axis_defaults[tag] = particle.value }
        italic_style = style_name.include?("Italic")
        roman_and_italic = particles.key?("ital") || particles.key?("slnt")
        fallbacks_in_fvar = AxisRegistry.fallbacks(axes).to_h
        unless particles.key?("wght")
          wght_axis = AxisRegistry.get("wght")
          fallbacks_in_fvar["wght"] =
            if wght_axis
              wght_axis.fallbacks.select do |fallback|
                # rubocop:disable-next Lint/FloatComparison
                fallback.value == 400.0
              end.first(1)
            else
              []
            end
        end
        wght_fallbacks = fallbacks_in_fvar["wght"] || []
        min_ital = axes.find { |axis| axis.tag == "ital" }&.min_value
        min_slnt = axes.find { |axis| axis.tag == "slnt" }&.min_value
        italic_runs =
          if roman_and_italic
            [false, true]
          elsif italic_style
            [true]
          else
            [false]
          end
        instances = []
        italic_runs.each do |italic|
          wght_fallbacks.each do |fallback|
            name = fallback.name.dup
            name += " Italic" if italic
            name = name.gsub("Regular Italic", "Italic")
            coords = axis_defaults.dup
            coords["wght"] = fallback.value if particles.key?("wght")
            if italic
              if min_ital
                coords["ital"] = min_ital
              elsif min_slnt
                coords["slnt"] = min_slnt
              end
            end
            values = {}
            axes.each do |axis|
              value = coords.key?(axis.tag) ? coords[axis.tag] : axis.default_value
              values[axis.tag] = FontspectorUtil.quantize_f32(value)
            end
            instances << Instance.new(name, values)
          end
        end
        instances
      end

      # `build_stat(font, &[])` axis values, keyed by [axis_tag, value_name].
      def build_stat_expected(name_table, axes)
        family_name = name_table.best_familyname || "New Font"
        subfamily = name_table.best_subfamilyname || "Regular"
        fallbacks_in_fvar = AxisRegistry.fallbacks(axes)
        fallbacks_in_names = AxisRegistry.name_table_fallbacks(family_name, subfamily, axes)
        records = []
        values = Hash.new { |hash, key| hash[key] = [] }
        seen = {}
        fallbacks_in_fvar.each do |tag, fallbacks|
          registry_axis = AxisRegistry.get(tag)
          next unless registry_axis

          seen[tag] = true
          records << tag
          fallback_values = fallbacks.map(&:value)
          fallbacks.each do |fallback|
            flags = fallback.value == registry_axis.default_value ? 0x2 : 0
            linked = AxisRegistry.linked_value(tag, fallback.value)
            linked = nil unless linked && fallback_values.include?(linked)
            values[tag] << [
              fallback.name,
              SimpleAxisValue.new(
                flags,
                FontspectorUtil.quantize_f32(fallback.value),
                linked && FontspectorUtil.quantize_f32(linked),
              ),
            ]
          end
        end
        fallbacks_in_names.each do |tag, fallback|
          next if seen[tag]

          seen[tag] = true
          records << tag
          linked = AxisRegistry.linked_value(tag, fallback.value)
          values[tag] << [
            fallback.name,
            SimpleAxisValue.new(
              0,
              FontspectorUtil.quantize_f32(fallback.value),
              linked && FontspectorUtil.quantize_f32(linked),
            ),
          ]
        end
        result = {}
        records.each do |tag|
          values[tag].each { |name, value| result[[tag, name]] = value }
        end
        result
      end

      # `stat_axis_values` on the font's own STAT table, filtered to +axes+.
      # Returns nil when the STAT table is absent.
      def stat_axis_values_current(font, axes)
        data = font.has_table?("STAT") ? font.table_data("STAT") : nil
        return nil unless data

        axis_tags = StatTable.axes(data).map(&:tag)
        result = {}
        StatTable.axis_values(data).each do |value|
          name = FontStyle.first_name_string(font, value.value_name_id)
          next if name.nil?

          case value.format
          when 1, 2, 3
            axis = axis_tags[value.axis_index]
            next unless axis && axes.include?(axis)

            raw = value.raw_values[0]
            linked = value.format == 3 ? FontspectorUtil.fixed_f32(value.raw_values[1]) : nil
            result[[axis, name]] = SimpleAxisValue.new(
              value.flags.to_i, FontspectorUtil.fixed_f32(raw), linked
            )
          end
        end
        result
      end
    end
  end
end
