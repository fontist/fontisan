# frozen_string_literal: true

module Fontisan
  module Face
    # The PostScript name of a variable font's named instance (Adobe TN #5902).
    #
    # `name` ID 6 names the font's **default** instance, so every instance of a
    # variable font embeds under the same name. TN #5902 names each instance: a
    # named instance's own `postScriptNameID` wins; otherwise the family prefix
    # (`name` ID 25, else the typographic family ID 16, else the family ID 1)
    # joined to the instance's subfamily with a hyphen, keeping only ASCII
    # letters and digits. A point no named instance covers is named by its axis
    # values (`AndreVar_900wght_5.5wdth`). At most 63 characters either way.
    #
    # Mirrors DesignCraft `crates/fonts/src/psname.rs` and fontisan-rs
    # `sfnt::psname` (commit f141dd47 / #81).
    module Psname
      # Longest PostScript name `name` ID 6 may carry (OpenType).
      MAX_LEN = 63

      # Axis values count as the same instance within this much (user units).
      AXIS_EPSILON = 1e-4

      # Hex characters the last-resort digest takes.
      DIGEST_LEN = 8

      # Characters a shortened name's readable `prefix-subfamily` gets.
      VISIBLE = MAX_LEN - DIGEST_LEN - 1

      # A shortened name keeps at least this much of the prefix.
      PREFIX_MIN = 8

      module_function

      # The PostScript name for the instance of +font+ at +coords+, or nil for
      # a static font; the default point gets the file's `name` ID 6.
      #
      # @param font [Fontisan::SfntFont]
      # @param coords [Hash{String=>Numeric}, Array<Array(String, Numeric)>]
      #   axis tag => user value
      # @return [String, nil]
      def instance_postscript_name(font, coords = {})
        fvar = table(font, "fvar")
        return nil unless fvar

        name = NameTable.table(font)
        return nil unless name

        axes = fvar.axes
        return nil if axes.empty?

        coords = normalize_coords(coords)
        instances = fvar.instances
        instance = instances.find { |ni| matches_instance?(axes, ni, coords, 0.0) } ||
          instances.find { |ni| matches_instance?(axes, ni, coords, AXIS_EPSILON) }
        return arbitrary_instance_name(fvar, axes, name, coords) unless instance

        psid = instance[:postscript_name_id]
        if psid && psid != 0xFFFF
          found = string(name, psid)
          if found
            kept = legal(found)
            return truncate(kept) unless kept.empty?
          end
        end
        prefix = family_prefix(name)
        return nil unless prefix

        subfamily = string(name, instance[:name_id])
        return nil unless subfamily

        subfamily = keep(subfamily)
        return nil if subfamily.empty?

        join(prefix, subfamily)
      end

      # @api private
      def normalize_coords(coords)
        pairs = case coords
                when Hash then coords.to_a
                when Array then coords
                else []
                end
        pairs.map do |tag, value|
          [tag.to_s.b.ljust(4, " ").byteslice(0, 4), to_f32(value.to_f)]
        end
      end

      # @api private
      def table(font, tag)
        return nil unless font.has_table?(tag)

        font.table(tag)
      rescue StandardError
        nil
      end

      # Round a Float to single precision, as Rust's `f32` arithmetic.
      def to_f32(value)
        [value].pack("e").unpack1("e")
      end

      # @api private
      def fixed_to_f32(raw)
        to_f32(raw.to_f) / 65_536.0
      end

      # @api private
      def axis_tag(axis)
        axis.axis_tag.to_s.b
      end

      # The value of +axis+ at +coords+ (its default when absent), inside the
      # axis. Compared, not clamped -- `fvar` is font data, and an f32 `clamp`
      # panics on a range whose minimum is past its maximum.
      # rubocop:disable Style/ComparableClamp
      def effective(axis, coords)
        tag = axis_tag(axis)
        default = fixed_to_f32(axis.default_value_raw)
        found = coords.find { |t, _| t == tag }
        asked = found ? found[1] : default
        min = fixed_to_f32(axis.min_value_raw)
        max = fixed_to_f32(axis.max_value_raw)
        return min if asked < min
        return max if asked > max

        asked
      end
      # rubocop:enable Style/ComparableClamp

      # A user coordinate as `fvar`'s 16.16 fixed point (saturating as Rust's
      # `as i32`).
      def to_fixed(value)
        fixed = (value.to_f * 65_536.0).round
        return 2_147_483_647 if fixed > 2_147_483_647
        return -2_147_483_648 if fixed < -2_147_483_648

        fixed
      end

      # The shortest decimal that reads back as the 16.16 value +v+ (TN #5902):
      # no trailing zeroes, no decimal point for a whole number, "0" for zero
      # and no "+".
      def fixed_decimal(v)
        x = v / 65_536.0
        (0..6).each do |places|
          s = format("%.#{places}f", x)
          back = s.to_f
          if (back * 65_536.0).round == v
            s = s.sub(/0+\z/, "").delete_suffix(".") if s.include?(".")
            return s == "-0" ? "0" : s
          end
        end
        x.to_s
      end

      # FNV-1a over the whole string, so two names that agree as far as the
      # limit still differ.
      def digest(s)
        s.bytes.reduce(0x811c_9dc5) do |h, b|
          ((h ^ b) * 0x0100_0193) & 0xFFFFFFFF
        end
      end

      # The characters a PostScript name may hold: printable ASCII except the
      # delimiters `[](){}<>/%` and space.
      def legal(s)
        s.each_char.select do |c|
          code = c.ord
          code >= 0x21 && code <= 0x7E && !"[](){}<>/%".include?(c)
        end.join
      end

      # ASCII letters and digits of +s+.
      def keep(s)
        s.each_char.select { |c| c.match?(/[A-Za-z0-9]/) }.join
      end

      # +s+ at most MAX_LEN characters.
      def truncate(s)
        s.length > MAX_LEN ? s[0, MAX_LEN] : s
      end

      # `prefix-subfamily`, or, when that is past MAX_LEN, both halves shortened
      # with a digest of the whole after them.
      def join(prefix, subfamily)
        whole = "#{prefix}-#{subfamily}"
        return whole if whole.length <= MAX_LEN

        sub_room = [VISIBLE - PREFIX_MIN - 1, subfamily.length].min
        short_prefix = prefix[0, VISIBLE - 1 - sub_room] || ""
        short_subfamily = subfamily[0, sub_room] || ""
        format("%<prefix>s-%<subfamily>s-%<digest>08x",
               prefix: short_prefix, subfamily: short_subfamily,
               digest: digest(whole))
      end

      # A `name` table string, preferring the US English Windows record a PDF
      # reader looks at (then Macintosh English, then Windows, Macintosh, any).
      def string(name, id)
        records = name.name_records
        pick = lambda do |platform, language|
          records.find do |r|
            r.name_id.to_i == id &&
              (platform.nil? || r.platform_id.to_i == platform) &&
              (language.nil? || r.language_id.to_i == language)
          end
        end
        record = pick.call(3, 0x0409) ||
          pick.call(1, 0) ||
          pick.call(3, nil) ||
          pick.call(1, nil) ||
          records.find { |r| r.name_id.to_i == id }
        return nil unless record

        text = NameTable.decode(name, record)
        return nil if text.nil? || text.gsub(/\A[[:space:]]+|[[:space:]]+\z/, "").empty?

        text
      end

      # TN #5902's family prefix: `name` ID 25, else the typographic family (ID
      # 16), else the family (ID 1), keeping ASCII letters and digits.
      def family_prefix(name)
        [25, 16, 1].each do |id|
          found = string(name, id)
          next unless found

          kept = keep(found)
          return kept unless kept.empty?
        end
        nil
      end

      # TN #5902's name for a point no named instance covers: the family
      # prefix, then `_<value><tag>` for each axis away from its default, in
      # `fvar` order.
      def arbitrary_instance_name(_fvar, axes, name, coords)
        return nil if axes.empty?

        prefix = family_prefix(name)
        return nil unless prefix

        out = prefix.dup
        axes.each do |axis|
          value = effective(axis, coords)
          fixed = to_fixed(value)
          next if fixed == to_fixed(fixed_to_f32(axis.default_value_raw))

          out << "_"
          out << fixed_decimal(fixed)
          out << keep(axis_tag(axis))
        end
        if out == prefix
          default_name = string(name, 6)
          return nil unless default_name

          kept = truncate(legal(default_name))
          return kept.empty? ? nil : kept
        end
        return out if out.length <= MAX_LEN

        # TN #5902's last resort: the prefix, "-", an identifier for this
        # instance, and "...".
        id = format("%08X", digest(out))
        room = MAX_LEN - 1 - id.length - 3
        "#{prefix[0, room]}-#{id}..."
      end

      def matches_instance?(axes, instance, coords, tolerance)
        raw = instance_raw_coords(instance)
        axes.zip(raw).all? do |axis, value_raw|
          want = fixed_to_f32(value_raw)
          diff = to_f32(effective(axis, coords) - want).abs
          diff <= tolerance
        end
      end

      # The instance's axis coordinates as raw 16.16 integers.
      def instance_raw_coords(instance)
        Array(instance[:coordinates]).map { |c| (c.to_f * 65_536.0).round }
      end
    end
  end
end
