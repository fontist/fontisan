# frozen_string_literal: true

require "spec_helper"
require "fontisan/ufo/compile"
require_relative "../../../support/cff2_charstring_evaluator"

RSpec.describe Fontisan::Ufo::Compile::Cff2Subrs do
  let(:evaluator) { Fontisan::SpecHelpers::Cff2CharStringEvaluator }

  def enc(value)
    described_class.encode_integer(value)
  end

  def rlineto(dx, dy)
    enc(dx) + enc(dy) + [5].pack("C")
  end

  def endchar
    [14].pack("C")
  end

  describe ".bias" do
    it "uses bias 107 for counts 0-1239" do
      expect(described_class.bias(0)).to eq(107)
      expect(described_class.bias(1239)).to eq(107)
    end

    it "uses bias 1131 for counts 1240-33899" do
      expect(described_class.bias(1240)).to eq(1131)
      expect(described_class.bias(33_899)).to eq(1131)
    end

    it "uses bias 32768 for counts 33900+" do
      expect(described_class.bias(33_900)).to eq(32_768)
    end
  end

  describe ".build_index" do
    it "builds an INDEX from subroutines" do
      bytes = described_class.build_index(["\x01".b, "\x02".b])
      expect(bytes.unpack1("N")).to eq(2)
    end

    it "builds an empty INDEX" do
      bytes = described_class.build_index([])
      expect(bytes.unpack1("N")).to eq(0)
    end
  end

  describe ".encode_integer" do
    it "encodes single-byte integers in -107..107" do
      expect(described_class.encode_integer(0).bytes).to eq([139])
      expect(described_class.encode_integer(-107).bytes).to eq([32])
      expect(described_class.encode_integer(107).bytes).to eq([246])
    end

    it "encodes two-byte integers in 108..1131 and -1131..-108" do
      expect(described_class.encode_integer(108).bytes).to eq([247, 0])
      expect(described_class.encode_integer(1131).bytes).to eq([250, 255])
      expect(described_class.encode_integer(-108).bytes).to eq([251, 0])
      expect(described_class.encode_integer(-1131).bytes).to eq([254, 255])
    end

    it "encodes 16-bit signed integers with the shortint prefix" do
      expect(described_class.encode_integer(32_767).bytes)
        .to eq([28, 127, 255])
      expect(described_class.encode_integer(-32_768).bytes)
        .to eq([28, 128, 0])
    end

    it "round-trips through the evaluator number decoder" do
      [-107, -1, 0, 1, 107, 108, 1131, -1131, 20_000, -20_000].each do |val|
        bytes = described_class.encode_integer(val)
        value, pos = evaluator.read_number(bytes, 0)
        expect(value).to eq(val)
        expect(pos).to eq(bytes.bytesize)
      end
    end
  end

  describe ".encode_call" do
    it "encodes a global subroutine call with bias 107" do
      # subr 0 -> operand -107 -> byte 32, callgsubr = 29
      expect(described_class.encode_call(0, count: 1, type: :global).bytes)
        .to eq([32, 29])
      # subr 107 -> operand 0 -> byte 139
      expect(described_class.encode_call(107, count: 108, type: :global).bytes)
        .to eq([139, 29])
    end

    it "encodes a local subroutine call with callsubr (10)" do
      expect(described_class.encode_call(0, count: 1, type: :local).bytes)
        .to eq([32, 10])
    end

    it "uses bias 1131 when the INDEX has at least 1240 entries" do
      # subr 0 -> operand -1131 -> [254, 255]
      expect(described_class.encode_call(0, count: 1240, type: :global).bytes)
        .to eq([254, 255, 29])
    end

    it "uses bias 32768 when the INDEX has at least 33900 entries" do
      # subr 0 -> operand -32768 -> shortint [28, 128, 0]
      expect(described_class.encode_call(0, count: 33_900, type: :global).bytes)
        .to eq([28, 128, 0, 29])
    end

    it "rejects unknown subroutine types" do
      expect do
        described_class.encode_call(0, count: 1, type: :sideways)
      end.to raise_error(ArgumentError, /unknown subroutine type/)
    end
  end

  describe ".subroutinize" do
    it "returns unchanged charstrings when no fragment repeats" do
      c1 = rlineto(10, 0) + endchar
      c2 = rlineto(20, 5) + endchar
      result = described_class.subroutinize([c1, c2])

      expect(result[:subrs]).to be_empty
      expect(result[:selected_count]).to eq(0)
      expect(result[:savings]).to eq(0)
      expect(result[:charstrings]).to eq([c1, c2])
    end

    it "extracts repeated fragments into global subroutines" do
      fragment = Array.new(4) { |i| rlineto(10 + i, 0) }.join
      c1 = enc(5) + enc(5) + [21].pack("C") + fragment + endchar
      c2 = enc(6) + enc(6) + [21].pack("C") + fragment + endchar

      result = described_class.subroutinize([c1, c2], type: :global)

      expect(result[:selected_count]).to eq(1)
      expect(result[:replaced_count]).to eq(2)
      expect(result[:savings]).to be_positive
      expect(result[:subrs].first).to eq(fragment + "\x0b".b)
      # callgsubr operand + endchar; move stays inline
      expect(result[:charstrings][0]).to eq(
        enc(5) + enc(5) + [21].pack("C") + "\x20\x1d\x0e".b,
      )
      expect(result[:charstrings][1]).to eq(
        enc(6) + enc(6) + [21].pack("C") + "\x20\x1d\x0e".b,
      )
      expect(result[:charstrings].sum(&:bytesize))
        .to be < [c1, c2].sum(&:bytesize)
    end

    it "encodes local callsubr operands when type is :local" do
      fragment = Array.new(4) { |i| rlineto(10 + i, 0) }.join
      c1 = enc(5) + enc(5) + [21].pack("C") + fragment + endchar
      c2 = enc(6) + enc(6) + [21].pack("C") + fragment + endchar

      result = described_class.subroutinize([c1, c2], type: :local)

      expect(result[:type]).to eq(:local)
      expect(result[:charstrings][0])
        .to end_with("\x20\x0a\x0e".b) # callsubr, not callgsubr
      expect(result[:charstrings][0].bytes).not_to include(29)
    end

    it "orders subroutines by savings and biases each call operand" do
      long_fragment = Array.new(6) { |i| rlineto(10 + i, 0) }.join
      short_fragment = Array.new(4) { |i| rlineto(20 + i, 5) }.join
      c1 = enc(1) + enc(1) + [21].pack("C") +
        long_fragment * 3 + short_fragment * 2 + endchar
      c2 = enc(2) + enc(2) + [21].pack("C") +
        long_fragment + short_fragment + endchar

      result = described_class.subroutinize([c1, c2], type: :global)

      expect(result[:selected_count]).to eq(2)
      # Long fragment has higher savings → subr index 0 (operand -107 = 32)
      # Short fragment → subr index 1 (operand -106 = 33)
      expect(result[:charstrings][1])
        .to include("\x20\x1d".b) # callgsubr subr 0
      expect(result[:charstrings][1])
        .to include("\x21\x1d".b) # callgsubr subr 1
    end

    it "accepts hash input and preserves keys" do
      fragment = Array.new(4) { |i| rlineto(10 + i, 0) }.join
      c1 = enc(5) + enc(5) + [21].pack("C") + fragment + endchar
      result = described_class.subroutinize({ 0 => c1, 1 => c1 })

      expect(result[:charstrings]).to be_a(Hash)
      expect(result[:charstrings].keys).to eq([0, 1])
      expect(result[:charstrings][0]).to eq(result[:charstrings][1])
    end

    it "subroutinizes repeated fragments within a single glyph" do
      fragment = Array.new(4) { |i| rlineto(10 + i, 0) }.join
      charstring = enc(0) + enc(0) + [21].pack("C") +
        fragment + fragment + endchar

      result = described_class.subroutinize([charstring])

      expect(result[:selected_count]).to eq(1)
      expect(result[:replaced_count]).to eq(2)
      expect(result[:savings]).to be_positive
    end

    it "notes savings against an empty INDEX baseline" do
      fragment = Array.new(4) { |i| rlineto(10 + i, 0) }.join
      c1 = enc(5) + enc(5) + [21].pack("C") + fragment + endchar
      c2 = enc(6) + enc(6) + [21].pack("C") + fragment + endchar

      result = described_class.subroutinize([c1, c2])
      index_size = described_class.build_index(result[:subrs]).bytesize
      expected = ([c1, c2].sum(&:bytesize) + 4) -
        (result[:charstrings].sum(&:bytesize) + index_size)
      expect(result[:savings]).to eq(expected)
    end
  end

  describe "blend preservation" do
    # fragment: base 100 with delta 20, out-of-range deltas, 1 blend,
    # then vertical move and line commands.
    def blend_fragment
      enc(100) + enc(20) + enc(1) + [16].pack("C") + # base+delta blend
        enc(40) + [4].pack("C") +
        rlineto(10, 0) + rlineto(0, 10) + rlineto(-10, -10)
    end

    it "keeps blend operands and offsets byte-identical inside the subr" do
      fragment = blend_fragment
      c1 = fragment + endchar
      c2 = fragment + enc(200) + endchar

      result = described_class.subroutinize(
        [c1, c2], type: :global, num_regions: 1
      )

      expect(result[:selected_count]).to eq(1)
      subr = result[:subrs].first
      expect(subr.byteslice(0, fragment.bytesize)).to eq(fragment)
      expect(subr.bytes.last).to eq(11) # return
      expect(subr.bytes).to include(16) # blend operator preserved
      expect(result[:charstrings][0]).to eq("\x20\x1d\x0e".b)
    end

    it "evaluates to identical outlines before and after subroutinization" do
      fragment = blend_fragment
      c1 = fragment + rlineto(3, 4) + endchar
      c2 = fragment + rlineto(5, 6) + endchar

      result = described_class.subroutinize(
        [c1, c2], type: :global, num_regions: 1
      )
      expect(result[:selected_count]).to eq(1)

      [0.0, 0.25, 0.5, 1.0].each do |scalar|
        before = [c1, c2].map do |cs|
          evaluator.evaluate(cs, region_scalars: [scalar])
        end
        after = result[:charstrings].map do |cs|
          evaluator.evaluate(cs, global_subrs: result[:subrs],
                                 region_scalars: [scalar])
        end
        expect(after).to eq(before)
      end
    end

    it "handles batched blend operands (multiple values per blend)" do
      # Two values: base 80 + delta 10*scalar, base 20 + delta 5*scalar
      batched = enc(80) + enc(10) + enc(20) + enc(5) +
        enc(2) + [16].pack("C") + [5].pack("C")
      repeated = batched * 4
      c1 = repeated + endchar
      c2 = repeated + rlineto(1, 2) + endchar

      result = described_class.subroutinize(
        [c1, c2], type: :global, num_regions: 1
      )

      expect(result[:selected_count]).to be >= 1
      before = [c1, c2].map do |cs|
        evaluator.evaluate(cs, region_scalars: [0.5])
      end
      after = result[:charstrings].map do |cs|
        evaluator.evaluate(cs, global_subrs: result[:subrs],
                               region_scalars: [0.5])
      end
      expect(after).to eq(before)
    end

    it "does not subroutinize blend charstrings when region count is unknown" do
      fragment = blend_fragment
      c1 = fragment + endchar
      c2 = fragment + endchar

      result = described_class.subroutinize([c1, c2], num_regions: nil)
      expect(result[:subrs]).to be_empty
      expect(result[:charstrings]).to eq([c1, c2])
    end
  end

  describe "hint preservation" do
    def hinted_charstring(mask_bytes)
      # 9 stems: 8 pairs in hstem, then 1 pair implicit before hintmask
      hstem_operands = Array.new(16) { |i| enc(i + 1) }.join
      stems = hstem_operands + [1].pack("C")
      implicit_vstem = enc(50) + enc(60)
      hintmask = [19].pack("C") + mask_bytes
      draw = (rlineto(10, 0) + rlineto(0, 10) + rlineto(-10, 0)) * 3
      stems + implicit_vstem + hintmask + draw + endchar
    end

    it "leaves hint operators and mask bytes inline in the caller" do
      mask = "\xC0\x80".b # 9 stems -> 2 mask bytes
      charstring = hinted_charstring(mask)
      hint_prefix = charstring.byteslice(0, 17 + 2 + 1 + 2)

      result = described_class.subroutinize([charstring, charstring.dup])

      expect(result[:selected_count]).to be >= 1
      # Hints are never placed inside the subroutine bodies
      result[:subrs].each do |subr|
        expect(subr.bytes).not_to include(19, 20)
      end
      # The hint prefix (stems + implicit vstem + hintmask + mask) is
      # preserved byte-for-byte at the start of each charstring.
      expect(result[:charstrings][0].start_with?(hint_prefix)).to be(true)
      expect(result[:charstrings][1].start_with?(hint_prefix)).to be(true)
      expect(result[:charstrings][0].b)
        .to include("\x13".b + mask)
    end

    it "preserves evaluated hints before and after subroutinization" do
      mask = "\xC0\x80".b
      charstring = hinted_charstring(mask)
      result = described_class.subroutinize([charstring, charstring.dup])

      before = evaluator.evaluate(charstring)
      after = evaluator.evaluate(result[:charstrings][0],
                                 global_subrs: result[:subrs])
      expect(after).to eq(before)
      expect(after[:hints].first[:op]).to eq(1)
      expect(after[:hints].last[:mask]).to eq(mask)
    end
  end
end
