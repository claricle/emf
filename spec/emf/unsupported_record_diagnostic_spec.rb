# frozen_string_literal: true

require "spec_helper"
require_relative "../support/native_wmf"
require_relative "conformance/support/emf_plus_builder"

# One unknown record type per format yields exactly one preserved_raw diagnostic
# carrying the type code and the file offset; the bytes still round-trip.
RSpec.describe "Unknown record diagnostics (one per format)" do
  include NativeWmfSupport

  def parse_ruby(bytes)
    previous = ENV.fetch("EMF_BACKEND", nil)
    ENV["EMF_BACKEND"] = "ruby"
    Emf.parse(bytes)
  ensure
    ENV["EMF_BACKEND"] = previous
  end

  def expect_single(bytes, index:, code:, offset:, type:)
    metafile = parse_ruby(bytes)
    expect(metafile.diagnostics.map(&:to_h)).to eq(
      [{ record_index: index, record_code: code, record_type: type, byte_offset: offset, disposition: :preserved_raw }]
    )
    expect(Emf.serialize(metafile)).to eq(bytes)
  end

  it "reports an unknown EMR record type" do
    unknown = Emf::SpecSupport::CraftedEmf.record(0x7FFF0001, "abcd".b)
    bytes = Emf::SpecSupport::CraftedEmf.build(records: [unknown])
    expect_single(bytes, index: 1, code: 0x7FFF0001, offset: Emf::SpecSupport::CraftedEmf::HEADER_SIZE,
                         type: "UNKNOWN(0x7FFF0001)")
  end

  it "reports an unknown WMF record function" do
    bytes = native_wmf_bytes([native_wmf_record(0x0214, [3, 7].pack("s<2")), native_wmf_record(0x80FE, "abcd")],
                             placeable: true)
    expect_single(bytes, index: 2, code: 0x80FE, offset: 50, type: "WMF_UNKNOWN(0x80FE)")
  end

  it "reports an unknown EMF+ record type" do
    plus = Emf::SpecSupport::EmfPlusBuilder
    comment = plus.comment(plus.header, plus.record(0x7FFF, body: "abcd"), plus.eof)
    bytes = Emf::SpecSupport::CraftedEmf.build(records: [comment])
    expect_single(bytes, index: 1, code: 0x7FFF, offset: 132, type: "EMFPLUS_UNKNOWN(0x7FFF)")
  end
end
