# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # CFF fonts must use post format 3; non-CFF fonts should avoid post
      # formats 3, 2.5 and 4.
      #
      # Port of Fontspector's `opentype/post_table_version` check.
      class OpentypePostTableVersionCheck < Check
        def self.call(font)
          version = post_version(font)
          cff = font.has_table?("CFF ")
          if cff
            return [] if version[0] == 3

            return [issue(severity: :error,
                          message: "CFF fonts must contain post format 3 table.",
                          location: "post.version")]
          end
          if version[0] == 3
            return [issue(severity: :warning,
                          message: "Post table format 3 use has niche use case " \
                                   "problems. Please review the check rationale " \
                                   "for additional details.",
                          location: "post.version")]
          end
          if version == [2, 5]
            return [issue(severity: :error,
                          message: "Post format 2.5 was deprecated in OpenType " \
                                   "1.3 and should not be used.",
                          location: "post.version")]
          end
          if version[0] == 4
            return [issue(severity: :error,
                          message: "According to Apple documentation, post " \
                                   "format 4 tables are no longer necessary and " \
                                   "should not be used.",
                          location: "post.version")]
          end
          []
        end

        def self.post_version(font)
          post = begin
            font.has_table?("post") ? font.table("post") : nil
          rescue StandardError
            nil
          end
          raw = post ? post.version_raw.to_i & 0xFFFFFFFF : 0
          [(raw >> 16) & 0xFFFF, (raw & 0xFFFF) >> 12]
        end
        private_class_method :post_version

        def self.code
          :"opentype/post_table_version"
        end
      end
    end
  end
end
