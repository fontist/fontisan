# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Bounded verification of TrueType hinting bytecode and CFF/CFF2 hint
      # operators. Emits structured issues instead of raising on malformed
      # data; execution is bounded by the verifiers' step/depth limits.
      class HintingBytecodeCheck < Check
        def self.call(font)
          issues = []
          if font.has_table?("glyf")
            issues.concat(verify_truetype(font))
          end
          if font.has_table?("CFF ") || font.has_table?("CFF2")
            issues.concat(verify_cff(font))
          end
          issues
        rescue StandardError => e
          [issue(severity: :error,
                 message: "hinting_bytecode check failed: #{e.class}: #{e.message}",
                 location: "hinting_bytecode")]
        end

        def self.code
          :hinting_bytecode
        end

        def self.verify_truetype(font)
          maxp = safe_table(font, "maxp")
          raw_fpgm = table_bytes(font, "fpgm")
          raw_prep = table_bytes(font, "prep")
          cvt = table_bytes(font, "cvt ")

          verifier = Hints::BytecodeVerifier.new(
            max_stack: maxp && maxp.max_stack_elements.to_i,
            cvt_count: cvt ? cvt.bytesize / 2 : 0,
            max_zones: maxp && maxp.max_zones.to_i,
            max_function_defs: maxp && maxp.max_function_defs.to_i,
            max_instruction_defs: maxp && maxp.max_instruction_defs.to_i,
            axis_count: axis_count(font),
          )
          findings = verifier.verify(
            fpgm: raw_fpgm,
            prep: raw_prep,
            glyphs: glyph_instructions(font, maxp),
          )
          findings.map do |finding|
            issue(severity: finding.severity.to_sym,
                  message: finding.message,
                  location: finding.location)
          end
        end
        private_class_method :verify_truetype

        def self.glyph_instructions(font, maxp)
          return [] unless maxp

          glyf = safe_table(font, "glyf")
          loca = safe_table(font, "loca")
          head = safe_table(font, "head")
          return [] unless glyf && loca && head

          loca.parse_with_context(head.index_to_loc_format, maxp.num_glyphs)
          Array.new(maxp.num_glyphs) do |gid|
            glyph = begin
              glyf.glyph_for(gid, loca, head)
            rescue StandardError
              nil
            end
            instructions = if glyph.is_a?(Tables::SimpleGlyph) ||
                glyph.is_a?(Tables::CompoundGlyph)
                             glyph.instructions
                           end
            { glyph_id: gid, instructions: instructions }
          end
        rescue StandardError
          []
        end
        private_class_method :glyph_instructions

        def self.verify_cff(font)
          findings = Hints::CffHintVerifier.new.verify_font(font)
          findings.map do |finding|
            issue(severity: finding.severity.to_sym,
                  message: finding.message,
                  location: finding.location)
          end
        end
        private_class_method :verify_cff

        def self.axis_count(font)
          fvar = safe_table(font, "fvar")
          fvar&.axes ? fvar.axes.length : 0
        rescue StandardError
          0
        end
        private_class_method :axis_count

        def self.safe_table(font, tag)
          font.table(tag)
        rescue StandardError
          nil
        end
        private_class_method :safe_table

        def self.table_bytes(font, tag)
          data = font.table_data(tag)
          return nil unless data

          data.b
        rescue StandardError
          nil
        end
        private_class_method :table_bytes
      end
    end
  end
end
