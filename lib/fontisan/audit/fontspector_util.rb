# frozen_string_literal: true

module Fontisan
  module Audit
    # Small numeric and text helpers shared by the wave-20 Fontspector ports,
    # reproducing Rust's f32 formatting and tabled's markdown table layout so
    # both engines emit identical messages.
    module FontspectorUtil
      module_function

      # The f32 value that corresponds to +value+ (Rust `as f32`).
      def f32(value)
        [value.to_f].pack("e").unpack1("e")
      end

      # A 16.16 fixed-point raw integer as an f32 (`Fixed::to_f32`).
      def fixed_f32(raw)
        f32(f32(raw.to_i).to_f * f32(1.0 / 65_536.0))
      end

      # `Fixed::from_f64(value as f64)` then `to_f32`: the quantised value a
      # font table stores and reads back.
      def quantize_f32(value)
        raw = (value.to_f * 65_536.0).round
        fixed_f32(raw)
      end

      # Rust's `format!("{}", value)` for an f32: the shortest decimal that
      # round-trips to the same f32, in plain (non-scientific) notation.
      def f32_to_s(value)
        target = f32(value)
        # rubocop:disable-next Lint/FloatComparison
        float_to_s(target, 9) { |s| f32(Float(s)) == target }
      end

      # Rust's `format!("{}", value)` for an f64.
      def f64_to_s(value)
        # rubocop:disable-next Lint/FloatComparison
        float_to_s(value.to_f, 17) { |s| Float(s) == value.to_f }
      end

      def float_to_s(x, max_precision)
        return "0" if x.zero?

        negative = x.negative?
        magnitude = x.abs
        digits = nil
        (1..max_precision).each do |precision|
          candidate = format("%.#{precision}g", magnitude)
          next unless yield(candidate)

          digits = candidate
          break
        end
        digits ||= format("%.#{max_precision}g", magnitude)
        body = plain_decimal(digits)
        negative ? "-#{body}" : body
      end
      private_class_method :float_to_s

      # Turn a shortest scientific/fixed `%g` string into plain decimal.
      def plain_decimal(text)
        return text unless text.include?("e") || text.include?("E")

        mantissa, exponent = text.downcase.split("e")
        exp = exponent.to_i
        sign = mantissa.start_with?("-") ? "-" : ""
        mantissa = mantissa.delete_prefix("-")
        whole, frac = mantissa.split(".")
        frac = frac.to_s
        all = whole + frac
        dec_point = whole.length + exp
        body = if dec_point <= 0
                 "0.#{'0' * -dec_point}#{all}"
               elsif dec_point >= all.length
                 "#{all}#{'0' * (dec_point - all.length)}"
               else
                 "#{all[0, dec_point]}.#{all[dec_point..]}"
               end
        body = body.sub(/\.?0+\z/, "") if body.include?(".")
        body = "0" if body.empty?
        "#{sign}#{body}"
      end
      private_class_method :plain_decimal

      # Remove all whitespace (Rust `split_whitespace().collect()`).
      def normalize_name(name)
        name.to_s.split.join
      end

      # Render a table exactly as `tabled`'s `Style::markdown()` does:
      # left-aligned cells with one space of padding and a `---` separator.
      def markdown_table(header, rows)
        all = [header] + rows
        widths = Array.new(header.length, 0)
        all.each do |row|
          row.each_with_index do |cell, i|
            len = cell.to_s.length
            widths[i] = len if len > widths[i]
          end
        end
        line = lambda do |row|
          "| #{row.each_with_index.map { |cell, i| cell.to_s.ljust(widths[i]) }.join(' | ')} |"
        end
        separator = "|#{widths.map { |w| '-' * (w + 2) }.join('|')}|"
        ([line.call(header), separator] + rows.map { |row| line.call(row) }).join("\n")
      end
    end
  end
end
