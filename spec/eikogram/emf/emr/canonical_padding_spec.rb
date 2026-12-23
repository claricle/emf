# frozen_string_literal: true

require "spec_helper"

# docs/canonical-serialization.adoc, "Padding and reserved bytes": with
# canonical: true the serializer writes alignment padding and reserved fields
# of typed records as zero and reports each non-zero span it clears.
RSpec.describe Eikogram::Emf::Emr::Serializer, "canonical padding and reserved bytes" do
  records = Eikogram::Emf::Emr::Binary::Records
  adapter = Eikogram::Emf::Model::Emr::Records::WireAdapter
  parser = Eikogram::Emf::Emr::Parser

  let(:header) do
    Eikogram::Emf::Emr::Binary::Header.new(i_type: 1, n_size: 88, d_signature: 0x464D4520, n_version: 0x10000,
                                           n_handles: 1, s_reserved: 0xBEEF).to_binary_s
  end
  # EMR_COMMENT with cbData 5: three alignment padding bytes follow the data.
  let(:comment) { [70, 20, 5].pack("V3") + "hello".b + "\xAA\xBB\xCC".b }
  # EMR_COLORCORRECTPALETTE: ihPalette, nFirstEntry, nPalEntries, nReserved.
  let(:color_correct) { [111, 24, 1, 0, 0, 0xDEAD].pack("V6") }
  # EMR_SETLINKEDUFIS: uNumLinkedUFI 1, one UFI, then 8 reserved bytes.
  let(:linked_ufis) { [119, 28, 1, 7, 9].pack("V5") + "RESERVED".b }
  # An unknown record type: kept verbatim, nothing in it is padding.
  let(:unknown) { [0x7777, 16, 0xFFFFFFFF, 0x01020304].pack("V4") }
  let(:eof) { [14, 20, 0, 0, 20].pack("V5") }
  let(:input) { header + comment + color_correct + linked_ufis + unknown + eof }
  let(:parsed) { parser.call(input) }

  def canonical(model)
    diagnostics = []
    [described_class.call(model, canonical: true, diagnostics: diagnostics), diagnostics]
  end

  it "writes the header sReserved, padding and reserved fields as zero" do
    out, = canonical(parsed)
    comment_at = 88
    expect(out.unpack1("v", offset: 58)).to eq(0)
    expect(out.byteslice(comment_at + 12, 8)).to eq("hello\0\0\0".b)
    expect(out.unpack1("V", offset: comment_at + 20 + 20)).to eq(0)
    expect(out.byteslice(comment_at + 20 + 24 + 20, 8)).to eq("\0".b * 8)
  end

  it "keeps every other byte, including an unknown record, as written" do
    out, = canonical(parsed)
    unknown_at = 88 + comment.bytesize + color_correct.bytesize + linked_ufis.bytesize
    expect(out.byteslice(unknown_at, unknown.bytesize)).to eq(unknown)
    expect(out.byteslice(88 + 12, 5)).to eq("hello")
    expect(out.byteslice(88 + 20, 20)).to eq(color_correct.byteslice(0, 20))
    expect(out.byteslice(88 + 44, 20)).to eq(linked_ufis.byteslice(0, 20))
    expect(out.byteslice(-20, 20)).to eq(eof)
  end

  it "reports a :canonical_normalized warning with the offset of each cleared span" do
    _, diagnostics = canonical(parsed)
    expect(diagnostics.map { |d| [d.kind, d.severity, d.offset, d.byte_length, d.record_index, d.record_type, d.field] })
      .to eq([
               [:canonical_normalized, :warning, 58, 2, 0, "EMR_HEADER", "sReserved"],
               [:canonical_normalized, :warning, 88 + 17, 3, 1, "EMR_COMMENT", "padding"],
               [:canonical_normalized, :warning, 108 + 20, 4, 2, "EMR_COLORCORRECTPALETTE", "nReserved"],
               [:canonical_normalized, :warning, 132 + 20, 8, 3, "EMR_SETLINKEDUFIS", "Reserved"]
             ])
    expect(diagnostics.first.message)
      .to eq("sReserved of EMR_HEADER (record 0) at byte 58 was non-zero; written as zero")
  end

  it "leaves the default output unchanged" do
    diagnostics = []
    expect(described_class.call(parsed, diagnostics: diagnostics)).to eq(input)
    expect(diagnostics).to be_empty
  end

  it "is idempotent and reports nothing for already-canonical input" do
    out, = canonical(parsed)
    again, diagnostics = canonical(parser.call(out))
    expect(again).to eq(out)
    expect(diagnostics).to be_empty
  end

  it "normalizes a record built from wire attributes" do
    wire = records::Comment.new(i_type: 70, cb_data: 1, data: "x\x01\x02\x03".b)
    wire.n_size = wire.num_bytes
    model = Eikogram::Emf::Model::Metafile.new(format: parsed.format, header: parsed.header,
                                               records: [adapter.new(wire: wire), parsed.records.last])
    out, diagnostics = canonical(model)
    expect(out.byteslice(88 + 12, 4)).to eq("x\0\0\0".b)
    expect(diagnostics.map(&:field)).to eq(%w[sReserved padding])
  end

  it "keeps bytes past the 4-byte alignment of the data verbatim" do
    long = [70, 20, 1].pack("V3") + "x\xAA\xAA\xAA".b + "MORE".b
    out, diagnostics = canonical(parser.call(header + long + eof))
    expect(out.byteslice(88, 20)).to eq([70, 20, 1].pack("V3") + "x\0\0\0MORE".b)
    expect(diagnostics.map(&:offset)).to eq([58, 88 + 13])
  end
end
