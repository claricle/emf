# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/text/utf16"
require_relative "../../../support/emf_plus_records"

RSpec.describe Eikogram::Emf::Text::Utf16 do
  include Eikogram::Emf::SpecSupport::EmfPlusRecords

  def problems(result)
    result.diagnostics.map { |problem| [problem.code, problem.byte_offset] }
  end

  def decode_record(type, data)
    padded = data + ("\0" * (-data.bytesize % 4))
    frame = Eikogram::Emf::EmfPlus::Parser.call(record(type, padded, data_size: data.bytesize)).first
    Eikogram::Emf::EmfPlus::Records.decode(frame)
  end

  it "decodes empty and valid multilingual text without diagnostics" do
    ["", "Hello Ω 世界"].each do |text|
      result = described_class.decode(text.encode(Encoding::UTF_16LE).freeze)
      expect(result.string).to eq(text)
      expect(result.string.encoding).to eq(Encoding::UTF_8)
      expect(result.diagnostics).to be_empty
    end
  end

  it "decodes a surrogate pair without diagnostics" do
    result = described_class.decode([0xD83D, 0xDE00].pack("v*"))
    expect(result.string).to eq("😀")
    expect(result.diagnostics).to be_empty
  end

  it "reports isolated high and low surrogates without consuming adjacent characters" do
    result = described_class.decode([0xDC00, 0x41, 0xD800, 0xD83D, 0xDE00, 0xD800].pack("v*"))
    expect(result.string).to eq("�A�😀�")
    expect(problems(result)).to eq([[:unpaired_surrogate, 0], [:unpaired_surrogate, 4], [:unpaired_surrogate, 10]])
  end

  it "replaces an odd trailing byte and reports its offset" do
    result = described_class.decode("A\0B".b.freeze)
    expect(result.string).to eq("A�")
    expect(problems(result)).to eq([[:odd_length, 2]])
  end

  it "reports a surrogate followed by an incomplete code unit" do
    result = described_class.decode("#{[0xD800].pack('v')}x")
    expect(result.string).to eq("�")
    expect(problems(result)).to eq([[:unpaired_surrogate, 0], [:odd_length, 2]])
  end

  it "preserves NULs and reports byte positions even after a surrogate pair" do
    result = described_class.decode([0, 0xD83D, 0xDE00, 0, 0x41].pack("v*"))
    expect(result.string).to eq("\0😀\0A")
    expect(problems(result)).to eq([[:embedded_nul, 0], [:embedded_nul, 6]])
  end

  let(:invalid_text) { [0xD800, 0, 0x41].pack("v*") }
  let(:expected_problems) { [[:unpaired_surrogate, 0], [:embedded_nul, 2]] }

  def diagnostic_pairs(record)
    record.text_diagnostics.map { |problem| [problem.code, problem.byte_offset] }
  end

  it "exposes diagnostics on ExtTextOutW before text is read and preserves its bytes" do
    klass = Eikogram::Emf::Emr::Binary::Records::ExtTextOutW
    wire = klass.new(i_type: 84, n_chars: 3, off_string: 76, trailing: invalid_text)
    bytes = wire.to_binary_s
    parsed = klass.read(bytes)
    expect(diagnostic_pairs(parsed)).to eq(expected_problems)
    expect(parsed.text).to eq("�\0A")
    expect(parsed.to_binary_s).to eq(bytes)
    parsed.trailing = "A\0B\0C\0".b
    expect(parsed.text_diagnostics).to be_empty
    expect(parsed.text).to eq("ABC")
  end

  it "keeps missing ExtTextOutW text nil with no decode diagnostics" do
    wire = Eikogram::Emf::Emr::Binary::Records::ExtTextOutW.new(n_chars: 3, off_string: 999)
    expect(wire.text).to be_nil
    expect(wire.text_diagnostics).to be_empty
  end

  it "exposes DrawString diagnostics without treating alignment padding as text" do
    data = [0, 0, 3].pack("V*") + [0.0, 0.0, 10.0, 10.0].pack("e*") + invalid_text
    wire = decode_record(0x401C, data)
    bytes = wire.to_binary
    expect(diagnostic_pairs(wire)).to eq(expected_problems)
    expect(wire.text).to eq("�\0A")
    expect(wire.to_binary).to eq(bytes)
    expect(wire.with(string_data: "A\0B\0C\0".b).text_diagnostics).to be_empty
  end

  it "diagnoses DrawDriverString code units only under CmapLookup" do
    data = [0, 1, 0, 3].pack("V*") + invalid_text + ([0.0] * 6).pack("e*")
    wire = decode_record(0x4036, data)
    bytes = wire.to_binary
    expect(diagnostic_pairs(wire)).to eq(expected_problems)
    expect(wire.text).to eq("�\0A")
    expect(wire.to_binary).to eq(bytes)
    indices = wire.with(options_flags: 0)
    expect(indices.text).to be_nil
    expect(indices.text_diagnostics).to be_empty
  end

  it "exposes Font family name diagnostics and preserves the object bytes" do
    data = [0xDBC01002].pack("V") + [12.5, 2, 0, 0, 3].pack("eVVVV") + invalid_text
    padded = "#{data}\0\0"
    frame = Eikogram::Emf::EmfPlus::Parser.call(record(0x4008, padded, flags: 6 << 8, data_size: data.bytesize)).first
    logical = Eikogram::Emf::EmfPlus::ObjectChain::LogicalObject.new([Eikogram::Emf::EmfPlus::Records.decode(frame)])
    font = Eikogram::Emf::EmfPlus::Objects.decode(logical)
    expect(diagnostic_pairs(font)).to eq(expected_problems)
    expect(font.family_name).to eq("�\0A")
    expect(font.to_binary).to eq(data)
  end
end
