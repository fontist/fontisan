# frozen_string_literal: true

module Fontisan
  module Audit
    # The Google Fonts Axis Registry (google-fonts-axisregistry 0.6.0 data):
    # registered axes with their display names, design ranges, defaults and
    # named fallbacks. Values are f32, matching Fontspector's registry crate.
    module AxisRegistry
      DATA_PATH = File.expand_path("data/axis_registry.tsv", __dir__)

      # One registered axis.
      Axis = Struct.new(:tag, :display_name, :min_value, :max_value,
                        :default_value, :fallbacks, keyword_init: true)
      # One named fallback value on an axis.
      Fallback = Struct.new(:name, :value)
      # A name particle for an axis default; +name+ is nil when the default is
      # not a named fallback.
      Particle = Struct.new(:name, :value, :elided)
      # A font's fvar axis in userspace coordinates.
      FontAxis = Struct.new(:tag, :default, keyword_init: true) do
        # The same value under the name the expected-font builders use.
        def default_value
          default
        end
      end
      # Fallback names whose presence does not elide the axis particle.
      OPSZ_ELIDE_NAMES = %w[Regular Italic 14pt].freeze
      AXIS_ORDER_TAIL = %w[opsz wdth wght ital slnt].freeze

      def self.parse_data
        axes = {}
        File.readlines(DATA_PATH, chomp: true).each do |line|
          next if line.empty? || line.start_with?("#")

          tag, display_name, min, max, default, fallback_spec = line.split("\t", 6)
          fallbacks = fallback_spec.to_s.split("|").filter_map do |entry|
            next if entry.empty?

            name, value = entry.split("=", 2)
            Fallback.new(name.freeze,
                         FontspectorUtil.f32(Float(value))).freeze
          end
          axes[tag] = Axis.new(
            tag: tag.freeze,
            display_name: display_name.freeze,
            min_value: FontspectorUtil.f32(Float(min)),
            max_value: FontspectorUtil.f32(Float(max)),
            default_value: FontspectorUtil.f32(Float(default)),
            fallbacks: fallbacks.freeze,
          ).freeze
        end
        axes.sort.to_h.freeze
      end
      private_class_method :parse_data

      AXES = Fontisan::RactorSupport.shareable(parse_data)

      # Google Fonts canonical axis order: registered custom (uppercase) tags
      # alphabetically, then opsz, wdth, wght, ital, slnt.
      AXIS_ORDER = (
        AXES.keys.select { |tag| tag == tag.upcase && tag.match?(/\A[A-Z]+\z/) }.sort +
        AXIS_ORDER_TAIL
      ).freeze

      module_function

      # The registered axis for +tag+, or nil.
      def get(tag)
        AXES[tag.to_s]
      end

      # The first fallback named +name+, as [axis_tag, Fallback], searching
      # axes in tag order (the registry crate's BTreeMap order).
      def get_fallback(name)
        AXES.each_value do |axis|
          fallback = axis.fallbacks.find { |f| f.name == name }
          return [axis.tag, fallback] if fallback
        end
        nil
      end

      # For each font axis in +axes+ order, the registered fallbacks whose
      # value lies within the axis' range, as [tag, [Fallback, ...]].
      def fallbacks(axes)
        axes.filter_map do |axis|
          registry_axis = get(axis.tag)
          next unless registry_axis

          values = registry_axis.fallbacks.select do |fallback|
            fallback.value >= axis.min_value && fallback.value <= axis.max_value
          end
          [registry_axis.tag, values]
        end
      end

      # Fallbacks whose names appear as tokens in the family (skipping the
      # first token) or subfamily names, on axes absent from the font.
      def name_table_fallbacks(family_name, subfamily_name, axes)
        axis_tags = axes.map(&:tag)
        tokens = family_name.to_s.split.drop(1) + subfamily_name.to_s.split
        tokens.filter_map do |token|
          tag, fallback = get_fallback(token)
          next unless tag
          next if axis_tags.include?(tag)

          [tag, fallback]
        end
      end

      # The registered fallback with the given +value+ on +axis_tag+, if any.
      def fallback_for_value(axis_tag, value)
        axis = get(axis_tag)
        return nil unless axis

        target = FontspectorUtil.f32(value)
        axis.fallbacks.find { |fallback| fallback.value == target }
      end

      # Google Fonts canonical axis order.
      def axis_order
        AXIS_ORDER
      end

      # Integral floats print as integers, matching the Fontspector messages.
      def format_number(value)
        value == value.to_i ? value.to_i.to_s : value.to_s
      end

      # Name particles for each font axis default, keyed in font axis order.
      def name_particles(axes)
        particles = {}
        axes.each do |axis|
          particles[axis.tag] =
            if axis.tag == "opsz"
              Particle.new("#{format_number(axis.default_value)}pt",
                           axis.default_value, true)
            else
              fallback = fallback_for_value(axis.tag, axis.default_value)
              registry_axis = get(axis.tag)
              if fallback
                elided = registry_axis &&
                  fallback.value == registry_axis.default_value &&
                  !OPSZ_ELIDE_NAMES.include?(fallback.name)
                Particle.new(fallback.name, axis.default_value,
                             elided ? true : false)
              else
                Particle.new(nil, axis.default_value, true)
              end
            end
        end
        particles
      end

      # The linked value for a default weight/italic fallback, mirroring the
      # registry crate's STAT builder.
      def linked_value(axis_tag, value)
        target = FontspectorUtil.f32(value)
        # rubocop:disable-next Lint/FloatComparison
        return FontspectorUtil.f32(700.0) if axis_tag == "wght" && target == 400.0
        # rubocop:disable-next Lint/FloatComparison
        return FontspectorUtil.f32(1.0) if axis_tag == "ital" && target == 0.0

        nil
      end
    end
  end
end
