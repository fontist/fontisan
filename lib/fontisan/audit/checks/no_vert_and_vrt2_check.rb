# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # The OpenType spec says 'vert' must never be used together with
      # 'vrt2' (a superset of 'vert').
      #
      # Port of Fontspector's `no_vert_and_vrt2` check.
      class NoVertAndVrt2Check < Check
        def self.call(font)
          return [] unless font.has_table?("GSUB")

          gsub = font.table("GSUB")
          return [] unless gsub

          features = (gsub.script_features || {}).values.flatten.uniq
          return [] unless features.include?("vert") && features.include?("vrt2")

          [issue(severity: :error,
                 message: "This font has both 'vert' and 'vrt2' GSUB features. " \
                          "The OpenType spec says 'vert' should never be used " \
                          "with 'vrt2', as 'vrt2' is a superset of 'vert'. " \
                          "Please remove the 'vert' feature.",
                 location: "GSUB.features.vert")]
        end

        def self.code
          :no_vert_and_vrt2
        end
      end
    end
  end
end
