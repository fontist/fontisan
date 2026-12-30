# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Fontspector skips `googlefonts/cjk_vertical_metrics_regressions` when
      # network access is disabled (`skip_network`) and otherwise compares the
      # font's vertical metrics against the family's Regular style fetched
      # from the Google Fonts API. The fontisan audit is offline and per-font,
      # with no remote history context, so the check skips without issues.
      class GooglefontsCjkVerticalMetricsRegressionsCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :"googlefonts/cjk_vertical_metrics_regressions"
        end
      end
    end
  end
end
