# frozen_string_literal: true

require "spec_helper"

RSpec.describe Fontisan::Tables::Cff2::CharstringParser do
  it "stops reading at endchar instead of treating trailing bytes as operands" do
    # 0 0 rmoveto, endchar, then an operand prefix with no payload: the parser
    # must stop at endchar and never decode the trailing 28.
    data = [139, 139, 21, 14, 28].pack("C*")

    parser = described_class.new(data)
    expect { parser.parse }.not_to raise_error
    expect(parser.path).to eq([{ type: :move_to, x: 0.0, y: 0.0 }])
  end
end
