# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Math signs conventionally share one advance width; outliers are
      # reported against the most common width.
      #
      # Port of Fontspector's `math_signs_width` check.
      class MathSignsWidthCheck < Check
        # rubocop:disable Metrics/CollectionLiteralLength -- Fontspector's fixed 314-codepoint list
        COMMON_WIDTH_MATH_CHARS = [
          43, 60, 61, 62, 172, 177, 215, 247, 8712, 8713, 8715, 8716, 8722,
          8723, 8724, 8733, 8735, 8736, 8737, 8738, 8759, 8760, 8761, 8762,
          8763, 8764, 8765, 8766, 8767, 8769, 8770, 8771, 8772, 8773, 8774,
          8775, 8776, 8777, 8778, 8779, 8780, 8781, 8782, 8783, 8784, 8785,
          8786, 8787, 8790, 8791, 8792, 8793, 8794, 8795, 8796, 8797, 8798,
          8799, 8800, 8801, 8802, 8803, 8804, 8805, 8806, 8807, 8808, 8809,
          8813, 8814, 8815, 8816, 8817, 8818, 8819, 8820, 8821, 8822, 8823,
          8824, 8825, 8826, 8827, 8828, 8829, 8830, 8831, 8832, 8833, 8834,
          8835, 8836, 8837, 8838, 8839, 8840, 8841, 8842, 8843, 8847, 8848,
          8849, 8850, 8866, 8867, 8868, 8869, 8872, 8880, 8881, 8882, 8883,
          8884, 8885, 8889, 8894, 8903, 8909, 8912, 8913, 8917, 8918, 8919,
          8922, 8923, 8924, 8925, 8926, 8927, 8928, 8929, 8930, 8931, 8932,
          8933, 8934, 8935, 8936, 8937, 8947, 8949, 8950, 8952, 8953, 8955,
          8957, 10176, 10179, 10180, 10195, 10196, 10614, 10616, 10617,
          10619, 10622, 10623, 10643, 10644, 10645, 10646, 10651, 10652,
          10653, 10654, 10655, 10656, 10657, 10658, 10659, 10660, 10661,
          10664, 10665, 10666, 10667, 10723, 10724, 10725, 10746, 10747,
          10786, 10787, 10788, 10789, 10790, 10791, 10792, 10793, 10794,
          10795, 10796, 10803, 10854, 10855, 10856, 10857, 10858, 10859,
          10860, 10861, 10862, 10863, 10864, 10865, 10866, 10867, 10871,
          10872, 10873, 10874, 10875, 10876, 10877, 10878, 10879, 10880,
          10881, 10882, 10883, 10884, 10885, 10886, 10887, 10888, 10889,
          10890, 10891, 10892, 10893, 10894, 10895, 10896, 10897, 10898,
          10899, 10900, 10901, 10902, 10903, 10904, 10905, 10906, 10907,
          10908, 10909, 10910, 10911, 10912, 10913, 10914, 10918, 10919,
          10920, 10921, 10922, 10923, 10924, 10925, 10926, 10927, 10928,
          10929, 10930, 10931, 10932, 10933, 10934, 10935, 10936, 10937,
          10938, 10941, 10942, 10943, 10944, 10945, 10946, 10947, 10948,
          10949, 10950, 10951, 10952, 10953, 10954, 10955, 10956, 10959,
          10960, 10961, 10962, 10963, 10964, 10965, 10966, 10975, 10976,
          10977, 10978, 10980, 10982, 10983, 10984, 10985, 10986, 10987,
          10995, 10996, 10997, 10998, 11001, 11002, 12306
        ].freeze
        # rubocop:enable Metrics/CollectionLiteralLength

        def self.call(font)
          cmap = font.table("cmap")
          hmtx = font.table("hmtx")
          hhea = font.table("hhea")
          maxp = font.table("maxp")
          return [] unless cmap && hmtx && hhea && maxp

          mappings = cmap.unicode_mappings
          hmtx.parse_with_context(hhea.number_of_h_metrics, maxp.num_glyphs) unless hmtx.parsed?
          widths = Hash.new { |h, k| h[k] = [] }
          COMMON_WIDTH_MATH_CHARS.each do |cp|
            gid = mappings[cp]
            next if gid.nil?

            metric = hmtx.metric_for(gid)
            width = metric ? metric[:advance_width].to_i : 0
            widths[width] << gid
          end
          widths.each_value(&:uniq!)
          return [] if widths.size <= 1

          most_common, _glyphs = widths.max_by { |_w, g| g.size }
          num_glyphs = widths.values.sum(&:size)
          summary = widths.reject { |w, _| w == most_common }.map do |w, gids|
            names = gids.map { |gid| glyph_name(font, gid) }.join(", ")
            "width=#{w}: #{names}"
          end.join("\n")
          [issue(severity: :warning,
                 message: "The most common width is #{most_common} among a set of " \
                          "#{num_glyphs} math glyphs. The following math glyphs " \
                          "have a different width, though:\n#{summary}",
                 location: "hmtx.advanceWidth")]
        end

        def self.glyph_name(font, gid)
          post = font.table("post")
          names = post.respond_to?(:glyph_names) ? post.glyph_names : nil
          names && names[gid] && !names[gid].empty? ? names[gid] : "glyph#{gid}"
        rescue StandardError
          "glyph#{gid}"
        end
        private_class_method :glyph_name

        def self.code
          :math_signs_width
        end
      end
    end
  end
end
