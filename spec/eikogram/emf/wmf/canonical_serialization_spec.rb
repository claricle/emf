# frozen_string_literal: true

require "spec_helper"

# docs/canonical-serialization.adoc, "WMF": canonical output recomputes Size,
# MaxRecord, HeaderSize and the placeable Checksum, and is idempotent.
RSpec.describe Eikogram::Emf::Wmf::Serializer, "canonical: true" do
  standard_hex = "0200090000031b0000000000050000000700050000001402ecfff6ff05000000fe7f00ff8001050000001302" \
                 "ff7f0080030000000000"
  placeable_prefix = "d7cdc69a00009cff38ff2c019001a00500000000a952"

  golden = {
    "standard-line" => [standard_hex].pack("H*"),
    "placeable-line" => [placeable_prefix + standard_hex].pack("H*")
  }

  def serialize(model) = described_class.call(model, canonical: true)

  golden.each do |name, bytes|
    context "with #{name}.wmf" do
      let(:input) { File.binread(File.expand_path("../../../fixtures/wmf/#{name}.wmf", __dir__)) }
      let(:model) { Eikogram::Emf::Wmf::Parser.call(input) }

      it "writes the golden bytes" do
        expect(serialize(model)).to eq(bytes)
        expect(input).to eq(bytes)
      end

      it "is idempotent" do
        once = serialize(model)
        expect(serialize(Eikogram::Emf::Wmf::Parser.call(once))).to eq(once)
      end

      it "matches the default serialization of canonical input" do
        expect(serialize(model)).to eq(described_class.call(model))
      end
    end
  end

  it "recomputes Size, MaxRecord and the placeable Checksum when the input lies" do
    lying = golden["placeable-line"].dup
    lying[22 + 6, 4] = [999].pack("V") # Size
    lying[22 + 12, 4] = [1].pack("V") # MaxRecord
    lying[20, 2] = [0].pack("v") # Checksum
    model = Eikogram::Emf::Wmf::Parser.call(lying)

    expect(serialize(model)).to eq(golden["placeable-line"])
  end

  it "rejects a non-boolean canonical flag" do
    model = Eikogram::Emf::Wmf::Parser.call(golden["standard-line"])
    expect { described_class.call(model, canonical: :yes) }.to raise_error(ArgumentError)
  end
end
