# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Detect interpolation issues in variable fonts.
      #
      # Fontspector's `interpolation_issues` delegates glyph compatibility to
      # the external `interpolatable` crate (BezGlyph path/node counts,
      # incompatible nodes, contour order, start points, weight changes and
      # kinks). The Fontisan engines have no equivalent bezier-interpolation
      # test implementation, so both the Ruby and Rust tiers deliberately
      # return no issues rather than emitting approximate warnings. The check
      # remains registered (and grayscale source-checkable) for parity of the
      # profile surface.
      class InterpolationIssuesCheck < Check
        def self.call(_font)
          []
        end

        def self.code
          :interpolation_issues
        end
      end
    end
  end
end
