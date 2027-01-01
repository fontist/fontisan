# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Port of Fontspector's `googlefonts/description/git_url` check.
      #
      # Fontspector applies this check to DESC side-car files in a
      # collection; the per-font audit has no such file context, so it skips
      # (emits no issues).
      class GooglefontsDescriptionGitUrlCheck < ContextSkippedCheck
        def self.code
          :"googlefonts/description/git_url"
        end
      end
    end
  end
end
