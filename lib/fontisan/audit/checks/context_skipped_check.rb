# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Base class for Fontspector checks that the per-font audit
      # deliberately skips (see `docs/VALIDATION.adoc`, "Fontspector parity").
      #
      # Fontspector runs these checks with context the audit does not
      # carry: a collection of sibling fonts, side-car files (`DESCRIPTION`,
      # `METADATA.pb`, `LICENSE`/`OFL.txt`), file paths, network access,
      # project configuration, or an external shaping/interpolation engine.
      # They are registered under their verbatim Fontspector ids so the
      # `fontspector` profile keeps the full 229-check surface, and return
      # no issues, like Fontspector without that context.
      #
      # This mirrors the Rust engine, where the same 76 checks are listed in
      # `audit::fontspector::CONTEXT_SKIPPED`.
      class ContextSkippedCheck < Check
        # Run the check against +font+.
        #
        # @param _font [SfntFont, BaseCollection]
        # @return [Array<Models::ValidationReport::Issue>]
        def self.call(_font)
          []
        end

        # @return [Boolean]
        def self.context_skipped?
          true
        end
      end
    end
  end
end
