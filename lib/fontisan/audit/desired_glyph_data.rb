# frozen_string_literal: true

require "json"

module Fontisan
  module Audit
    # Expected glyph contour counts from Fontspector's desired_glyph_data.json,
    # keyed by glyph name and by Unicode codepoint (decimal keys in the JSON).
    module DesiredGlyphData
      DATA_PATH = File.expand_path("data/desired_glyph_data.json", __dir__)
      RAW = JSON.parse(File.read(DATA_PATH))

      BY_NAME = Fontisan::RactorSupport.shareable(
        RAW["by_name"].to_h do |name, indices|
          [name.freeze, indices.map(&:to_i).sort.freeze]
        end.freeze,
      )

      BY_UNICODE = Fontisan::RactorSupport.shareable(
        RAW["by_unicode"].to_h do |codepoint, indices|
          [codepoint.to_i, indices.map(&:to_i).sort.freeze]
        end.freeze,
      )
    end
  end
end
