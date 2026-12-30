# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Variable fonts should vary sidebearings and advance widths consistently
      # across the designspace.
      #
      # Port of Fontspector's `suspicious_sidebearings` check. Locations are the
      # gvar tuple peaks / HVAR variation-region peaks plus the default and
      # named-instance locations (falling back to the axis-extreme cartesian
      # product when the font carries no variation peaks). Metrics come from
      # hmtx plus HVAR deltas; glyf outline bounds are read from the glyph
      # header (CFF/CFF2 fonts have no outline bounds here, so their right side
      # bearing equals the advance width, as Fontspector does for glyphs whose
      # bounds are unavailable).
      class SuspiciousSidebearingsCheck < Check
        Z_SCORE_THRESHOLD = 10.0
        MAX_LOCATIONS = 10_000

        def self.call(font)
          return [] unless font.has_table?("fvar")

          fvar = Wave21Support.parse_fvar(Wave21Support.table_data(font, "fvar"))
          return [] if fvar.nil? || fvar.axes.empty?

          metrics = Wave21Support.hmtx_metrics(font)
          return [] unless metrics

          axes = fvar.axes
          avar = Wave21Support.parse_avar(Wave21Support.table_data(font, "avar"))
          hvar = Wave21Support.parse_hvar(Wave21Support.table_data(font, "HVAR"))
          gvar_data = Wave21Support.table_data(font, "gvar")
          glyf = Wave21Support.glyf_slices(font)

          locations = designspace_peaks(axes, avar, fvar, gvar_data, hvar,
                                        glyf, metrics.length)
          return [] if locations.empty?

          location_names = locations.map do |location|
            describe_location(axes, avar, location)
          end
          glyph_names = Array.new(metrics.length) do |gid|
            Wave21Support.glyph_name(font, gid)
          end
          location = issue_location(font)

          default = metrics_at(hvar, glyf, metrics,
                               Array.new(axes.length, 0.0))
          at_locations = locations.map do |coords|
            metrics_at(hvar, glyf, metrics, coords)
          end

          issues = []
          measurements = [
            ["left sidebearings", 0],
            ["right sidebearings", 1],
            ["advance widths", 2],
          ]
          measurements.each do |measurement_name, index|
            variations = Array.new(metrics.length) do |gid|
              at_locations.map do |values|
                (values[gid][index] - default[gid][index]).abs
              end
            end
            issues.concat(detect_outliers(variations, glyph_names,
                                          location_names, Z_SCORE_THRESHOLD,
                                          measurement_name, location))
          end
          issues
        end

        def self.designspace_peaks(axes, avar, fvar, gvar_data, hvar, glyf,
                                   num_glyphs)
          axis_count = axes.length
          locations = {}
          gvar_peaks(gvar_data, glyf, num_glyphs, axis_count).each do |peak|
            locations[peak] = true if peak.length == axis_count
          end
          hvar&.region_peaks&.each do |peak|
            locations[peak] = true if peak.length == axis_count
          end
          if locations.empty?
            locations = {}
            interesting_locations(axes, avar, fvar).each do |location|
              locations[location] = true
            end
          end
          locations[Array.new(axis_count, 0.0)] = true
          fvar.instances.each do |coords|
            locations[Wave21Support.normalize_user(axes, avar, coords)] = true
          end
          locations.keys.sort.first(MAX_LOCATIONS)
        end

        def self.gvar_peaks(gvar_data, glyf, num_glyphs, axis_count)
          return [] if gvar_data.nil?

          reader = Fontisan::Variation::Instancing::GvarReader.new(gvar_data)
          peaks = []
          num_glyphs.times do |gid|
            slice = glyf && glyf[gid]
            info = Wave21Support.outline_info(slice)
            next unless info

            tuples = begin
              reader.tuples_for(gid, info[:point_count] + 4)
            rescue StandardError
              []
            end
            tuples.each do |tuple|
              peak = tuple.peak
              peaks << peak if peak && peak.length == axis_count
            end
          end
          peaks
        rescue StandardError
          []
        end

        def self.interesting_locations(axes, avar, fvar)
          axis_values = Array.new(axes.length) { {} }
          fvar.instances.each do |coords|
            coords.each_with_index do |value, index|
              axis_values[index][value] = true if index < axes.length
            end
          end
          axes.each_with_index do |axis, index|
            axis_values[index][axis.default_value] = true
            axis_values[index][axis.min_value] = true
            axis_values[index][axis.max_value] = true
          end
          lists = axis_values.map { |values| values.keys.sort }
          combos = [[]]
          lists.each do |values|
            combos = combos.flat_map do |prefix|
              values.map { |value| prefix + [value] }
            end
          end
          combos.map do |user|
            Wave21Support.normalize_user(axes, avar, user)
          end
        end

        def self.describe_location(axes, avar, location)
          has_avar2 = !avar.nil? && avar.v2_store
          user = Wave21Support.denormalize(axes, avar, location)
          parts = []
          location.each_with_index do |coord, index|
            axis = axes[index]
            next if axis.nil? || coord.zero?

            value = has_avar2 ? coord : user[index]
            parts << "#{axis.tag}=#{Wave21Support.format_2(value)}"
          end
          if parts.empty?
            "the default location"
          elsif has_avar2
            "#{parts.join(', ')} (normalized)"
          else
            parts.join(", ")
          end
        end

        # [[lsb, rsb, aw], ...] per glyph at +coords+.
        def self.metrics_at(hvar, glyf, metrics, coords)
          metrics.each_with_index.map do |(advance, lsb), gid|
            adv_delta = hvar ? hvar.advance_delta_int(gid, coords) : 0
            lsb_delta = hvar ? hvar.lsb_delta_int(gid, coords) : 0
            aw = [advance + adv_delta, 0].max.to_f
            lsb_value = (lsb + lsb_delta).to_f
            slice = glyf && glyf[gid]
            x_max = if slice && slice.bytesize >= 10
                      Wave21Support.i16(slice, 6)
                    end
            rsb = x_max.nil? ? aw : aw - x_max
            [lsb_value, rsb, aw]
          end
        end

        def self.detect_outliers(measurements, glyph_names, location_names,
                                 threshold, measurement_name, location)
          num_locations = location_names.length
          return [] if num_locations.zero?

          stats = Array.new(num_locations) do |index|
            sum = 0.0
            count = 0
            measurements.each do |values|
              next if values.nil? || values[index].nil?

              sum += values[index]
              count += 1
            end
            next [0.0, 0.0] if count.zero?

            mean = sum / count
            squares = 0.0
            measurements.each do |values|
              next if values.nil? || values[index].nil?

              delta = values[index] - mean
              squares += delta * delta
            end
            [mean, Math.sqrt(squares / count)]
          end

          issues = []
          measurements.each_with_index do |values, gid|
            next if values.nil?

            outliers = []
            values.each_with_index do |variation, index|
              mean, std = stats[index]
              z_score = std.positive? ? (variation - mean).abs / std : 0.0
              outliers << [index, z_score] if z_score > threshold
            end
            next if outliers.empty?

            max_z = outliers.map { |_index, z| z }.max
            names = outliers.map { |index, _z| location_names[index] }
            message = "Glyph #{Wave21Support.debug_str(glyph_names[gid])} " \
                      "has suspiciously high variation " \
                      "(z-score #{Wave21Support.format_2(max_z)}) in " \
                      "#{measurement_name} at locations:\n    " \
                      "#{names.join("\n    ")}"
            issues << issue(severity: :warning, message: message,
                            location: location)
          end
          issues
        end

        def self.issue_location(font)
          if font.has_table?("gvar")
            "gvar"
          elsif font.has_table?("HVAR")
            "HVAR"
          else
            "fvar"
          end
        end

        def self.code
          :suspicious_sidebearings
        end
      end
    end
  end
end
