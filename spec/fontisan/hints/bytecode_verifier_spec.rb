# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Hints::BytecodeVerifier do
  def verify_glyph(bytes, **)
    described_class.new(**).verify(
      glyphs: [{ glyph_id: 1, instructions: bytes.pack("C*") }],
    )
  end

  def messages(findings)
    findings.map(&:message)
  end

  describe "stack and encoding validation" do
    it "accepts a balanced trivial program" do
      findings = verify_glyph([0xB0, 0x01, 0x21]) # PUSHB 1; POP
      expect(findings).to be_empty
    end

    it "reports stack underflow" do
      findings = verify_glyph([0x21]) # POP
      expect(messages(findings)).to include(
        a_string_matching(/stack underflow at POP: needs 1 operand\(s\), stack has 0/),
      )
      expect(findings.first.severity).to eq("error")
    end

    it "reports stack overflow against maxStackElements" do
      findings = verify_glyph([0xB1, 0x01, 0x02], max_stack: 1)
      expect(messages(findings)).to include(
        a_string_matching(/stack depth 2 exceeds maxp\.maxStackElements \(1\)/),
      )
      expect(findings.first.severity).to eq("warning")
    end

    it "reports truncated PUSH data" do
      findings = verify_glyph([0x40, 0x03, 0x01]) # NPUSHB count=3, one byte
      expect(messages(findings)).to include(
        a_string_matching(/truncated NPUSHB: expected 3 data byte\(s\), got 1/),
      )
    end

    it "reports unknown opcodes" do
      findings = verify_glyph([0x8F])
      expect(messages(findings)).to include("unknown opcode 0x8F")
    end
  end

  describe "control flow and functions" do
    it "reports a jump target that is not an instruction boundary" do
      findings = verify_glyph([0xB0, 0x05, 0x1C]) # PUSHB 5; JMPR
      expect(messages(findings)).to include(
        a_string_matching(/jump target .* is not an instruction boundary/),
      )
    end

    it "bounds an infinite JMPR loop with the step cap" do
      # PUSHB 1; PUSHW -5; JMPR -> back to offset 0 while growing the stack.
      program = [0xB0, 0x01, 0xB8, 0xFF, 0xFB, 0x1C]
      findings = verify_glyph(program, limits: { steps: 40 })
      expect(messages(findings)).to include(
        a_string_matching(/analysis step limit \(40\) reached/),
      )
    end

    it "reports calls to undefined functions" do
      findings = verify_glyph([0xB0, 0x09, 0x2B]) # PUSHB 9; CALL
      expect(messages(findings)).to include("CALL to undefined function 9")
    end

    it "bounds recursive function calls" do
      fpgm = [0xB0, 0x00, 0x2C, 0xB0, 0x00, 0x2B, 0x2D].pack("C*")
      verifier = described_class.new(limits: { call_depth: 4, steps: 200 })
      findings = verifier.verify(
        fpgm: fpgm,
        glyphs: [{ glyph_id: 1, instructions: [0xB0, 0x00, 0x2B].pack("C*") }],
      )
      expect(messages(findings)).to include(
        a_string_matching(/function call depth limit \(4\) exceeded/),
      )
    end
  end

  describe "CVT and maxp limits" do
    it "reports out-of-range CVT indices" do
      findings = verify_glyph([0xB0, 0x05, 0x45], cvt_count: 2) # PUSHB 5; RCVT
      expect(messages(findings)).to include(
        a_string_matching(/RCVT CVT index 5 out of range \(cvt has 2 entries\)/),
      )
    end

    it "reports invalid maxZones" do
      findings = verify_glyph([], max_zones: 3)
      expect(messages(findings)).to include(
        a_string_matching(/maxp\.maxZones is 3 but must be 1 or 2/),
      )
    end
  end
end
