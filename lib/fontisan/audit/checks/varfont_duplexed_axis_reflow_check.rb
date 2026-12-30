# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Variable fonts with duplexed axes (GRAD, ROND) must not vary horizontal
      # advances or kerning across the designspace.
      #
      # Port of Fontspector's `varfont/duplexed_axis_reflow` check. Every gvar
      # tuple whose peak affects a duplexed axis is inspected for a non-zero
      # x delta on the advance-width phantom point (glyph point count + 1).
      # When GDEF carries an item variation store, GPOS PairPos rules whose
      # xAdvance device is a VariationIndex in a region affected by a duplexed
      # axis are also reported.
      class VarfontDuplexedAxisReflowCheck < Check
        DUPLEXED_AXES = ["GRAD", "ROND"].freeze

        def self.call(font)
          fvar = Wave21Support.parse_fvar(Wave21Support.table_data(font, "fvar"))
          axes = fvar ? fvar.axes : []
          axis_indices = []
          axes.each_with_index do |axis, index|
            axis_indices << index if DUPLEXED_AXES.include?(axis.tag)
          end
          return [] if axis_indices.empty?

          gvar_data = Wave21Support.table_data(font, "gvar")
          if gvar_data.nil?
            raise "Font is not a TrueType variable font (missing gvar table)"
          end

          issues = []
          bad_glyphs = glyph_reflow_issues(font, axes, axis_indices, gvar_data)
          bad_glyphs.keys.sort.each do |tag|
            entries = bad_glyphs[tag].keys.sort_by { |gid, position| [gid, position] }
            items = entries.map do |gid, position|
              "#{Wave21Support.glyph_name(font, gid)} at position #{position}"
            end
            issues << issue(
              severity: :error,
              message: "The following glyphs have variation in horizontal " \
                       "advance due to duplexed axis #{tag}:\n" \
                       "#{Wave21Support.bullet_list(items)}",
              location: "gvar",
            )
          end

          issues.concat(kerning_reflow_issues(font, axis_indices))
          issues
        end

        def self.glyph_reflow_issues(font, axes, axis_indices, gvar_data)
          glyf = Wave21Support.glyf_slices(font)
          maxp = Wave21Support.table_data(font, "maxp")
          num_glyphs = maxp && Wave21Support.u16(maxp, 4)
          return {} unless glyf && num_glyphs

          reader = Fontisan::Variation::Instancing::GvarReader.new(gvar_data)
          bad_glyphs = {}
          num_glyphs.times do |gid|
            info = Wave21Support.outline_info(glyf[gid])
            next unless info

            tuples = begin
              reader.tuples_for(gid, info[:point_count] + 4)
            rescue StandardError
              []
            end
            hadvance_point = info[:point_count] + 1
            tuples.each do |tuple|
              peak = tuple.peak || []
              affected = axis_indices.select do |index|
                value = peak[index]
                !value.nil? && value != 0.0
              end
              next if affected.empty?

              advance_delta = delta_x_at(tuple, hadvance_point)
              next if advance_delta.nil? || advance_delta.zero?

              position = position_string(axes, peak)
              affected.each do |index|
                tag = axes[index].tag
                bad_glyphs[tag] ||= {}
                bad_glyphs[tag][[gid, position]] = true
              end
            end
          end
          bad_glyphs
        rescue StandardError
          {}
        end

        def self.delta_x_at(tuple, point)
          points = tuple.points
          dx = tuple.dx || []
          if points.nil?
            dx[point]
          else
            index = points.index(point)
            index ? dx[index] : nil
          end
        end

        def self.position_string(axes, peak)
          parts = []
          peak.each_with_index do |value, index|
            axis = axes[index]
            next unless axis

            parts << "#{axis.tag}=#{Wave21Support.format_number(value)}"
          end
          parts.join(", ")
        end

        def self.kerning_reflow_issues(font, axis_indices)
          gpos = Wave21Support.table_data(font, "GPOS")
          gdef = Wave21Support.table_data(font, "GDEF")
          return [] unless gpos && gdef

          store = gdef_var_store(gdef)
          return [] unless store

          kernels = Wave21Support.gpos_kernels(gpos)
          return [] if kernels.empty?

          issues = []
          effective_regions = {}
          axis_indices.each do |index|
            store.regions.each_with_index do |region, region_index|
              axis = region[index]
              next unless axis

              if axis.start != axis.peak || axis.peak != axis.finish
                effective_regions[region_index] = true
              end
            end
            next if effective_regions.empty?

            pair = first_variation_kern_pair(gpos, kernels, store,
                                             effective_regions)
            next unless pair

            left, right = pair
            issues << issue(
              severity: :error,
              message: "Kerning rules cause variation in horizontal advance " \
                       "on a duplexed axis (e.g. " \
                       "#{Wave21Support.glyph_name(font, left)}/" \
                       "#{Wave21Support.glyph_name(font, right)})",
              location: "GPOS.lookups",
            )
          end
          issues
        end

        def self.gdef_var_store(data)
          return nil if data.bytesize < 18

          major = Wave21Support.u16(data, 0)
          minor = Wave21Support.u16(data, 2)
          return nil unless major == 1 && minor >= 3

          offset = Wave21Support.u32(data, 14)
          return nil if offset.nil? || offset.zero?

          Wave21Support.parse_var_store(data, offset)
        end

        def self.first_variation_kern_pair(gpos, kernels, store,
                                           effective_regions)
          kernels.each do |kernel|
            if kernel[:format] == 1
              kernel[:devices].each do |left, right, device_abs|
                next unless variation_device_matches?(gpos, store,
                                                      effective_regions,
                                                      device_abs)

                return [left, right]
              end
            else
              kernel[:c1_count].times do |i|
                kernel[:c2_count].times do |j|
                  device_abs = kernel[:device_cells][[i, j]]
                  next unless device_abs
                  next unless variation_device_matches?(gpos, store,
                                                        effective_regions,
                                                        device_abs)

                  left = kernel[:class1].select { |_gid, cls| cls == i }.keys.min
                  right = kernel[:class2].select { |_gid, cls| cls == j }.keys.min
                  return [left, right] if left && right
                end
              end
            end
          end
          nil
        end

        def self.variation_device_matches?(gpos, store, effective_regions,
                                           device_abs)
          format_version = Wave21Support.u16(gpos, device_abs + 4)
          return false unless format_version == 0x8000

          outer = Wave21Support.u16(gpos, device_abs)
          inner = Wave21Support.u16(gpos, device_abs + 2)
          return false unless outer && inner

          values = Wave21Support.var_data_row_values(store, outer, inner)
          return false unless values

          data = store.datas[outer]
          values.each_with_index do |value, index|
            region_index = data.region_indices[index]
            next unless effective_regions[region_index]

            return true if value != 0
          end
          false
        end

        def self.code
          :"varfont/duplexed_axis_reflow"
        end
      end
    end
  end
end
