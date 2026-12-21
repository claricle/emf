# frozen_string_literal: true

require "spec_helper"

# docs/canonical-serialization.adoc, "Padding and reserved bytes": canonical
# output writes padding and reserved bytes of typed records as zero, raw
# records stay verbatim, and parsing reports non-zero padding once per record.
RSpec.describe Emf::Emr::Serializer, "canonical padding and reserved bytes" do
  let(:header) do
    Emf::Emr::Binary::Header.new(
      i_type: 1, n_size: 108, d_signature: 0x464D4520, n_version: 0x10000,
      n_bytes: 1, n_records: 1, n_handles: 1, s_reserved: 0xBEEF
    ).to_binary_s
  end
  # EMR_EXTTEXTOUTW at 108: 3 characters at offset 76 (6 string bytes), then 2 padding bytes.
  let(:text_pad) { "\xAA\xBB".b }
  let(:text) do
    # type, size, bounds, mode, scales, reference, nChars, offString, options, rcl, offDx
    fields = [84, 84, 0, 0, 0, 0, 1, 0, 0, 0, 0, 3, 76, 0, 0, 0, 0, 0, 0]
    fields.pack("V*") + "a\0b\0c\0".b + text_pad
  end
  # EMR_PIXELFORMAT at 192: a 40-byte descriptor whose bReserved (byte 27) is non-zero.
  let(:pixel_format) { [104, 48].pack("V2") + ("\0".b * 27) + "\x7F".b + ("\0".b * 12) }
  let(:unknown) { [0x7F000001, 16, 0xAAAAAAAA, 0xBBBBBBBB].pack("V4") } # no decoder: kept verbatim
  let(:eof) { [14, 20, 0, 0, 20].pack("V5") }
  let(:input) { header + text + pixel_format + unknown + eof }
  let(:parsed) { Emf::Emr::Parser.call(input) }
  let(:padding_diagnostics) { parsed.diagnostics.select { |d| d.kind == :nonzero_padding } }

  it "builds typed records that parse as typed records" do
    expect(text.bytesize).to eq(84)
    expect(parsed.records.map { |r| r.wire_class.name.split("::").last }).to eq(%w[ExtTextOutW PixelFormat Raw Eof])
  end

  it "reports one diagnostic for the header and one for each typed record with non-zero padding" do
    expect(padding_diagnostics.map(&:to_h)).to eq(
      [{ record_index: 0, record_code: 1, record_type: "EMR_HEADER", byte_offset: 0, disposition: :preserved_raw },
       { record_index: 1, record_code: 84, record_type: "EMR_EXTTEXTOUTW", byte_offset: 108, disposition: :preserved_raw },
       { record_index: 2, record_code: 104, record_type: "EMR_PIXELFORMAT", byte_offset: 192, disposition: :preserved_raw }]
    )
  end

  it "writes padding and reserved bytes as zero with canonical: true" do
    out = described_class.call(parsed, canonical: true)

    expect(out.byteslice(58, 2)).to eq("\0\0".b)
    expect(out.byteslice(108 + 82, 2)).to eq("\0\0".b)
    expect(out.getbyte(192 + 8 + 27)).to eq(0)
    expect(out.byteslice(108, 82)).to eq(text.byteslice(0, 82)) # the fields and the string are kept
  end

  # The padding knowledge (ranges and their diagnostics) lives in the Serializer, keeping
  # Emf::Emr::Parser under the Metrics/ModuleLength limit.
  it "builds the diagnostics from the serializer, which owns the padding ranges" do
    from_serializer = described_class.padding_diagnostics(parsed.header, parsed.records, input.b)

    expect(from_serializer).to eq(padding_diagnostics)
    expect(Emf::Emr::Parser).not_to respond_to(:padding_diagnostics)
  end

  it "keeps a raw record verbatim" do
    out = described_class.call(parsed, canonical: true)

    expect(out).to include(unknown)
    expect(parsed.diagnostics.map(&:kind)).to include(:unsupported_record)
  end

  it "keeps the stored bytes without canonical:" do
    expect(described_class.call(parsed)).to eq(input)
  end

  it "reports nothing for the canonical output, which is idempotent" do
    out = described_class.call(parsed, canonical: true)
    again = Emf::Emr::Parser.call(out)

    expect(again.diagnostics.map(&:kind)).not_to include(:nonzero_padding)
    expect(described_class.call(again, canonical: true)).to eq(out)
  end

  it "reports nothing for zero padding" do
    clean = header.dup.tap { |bytes| bytes[58, 2] = "\0\0".b } + text.dup.tap { |bytes| bytes[82, 2] = "\0\0".b } +
            pixel_format.dup.tap { |bytes| bytes[35] = "\0" } + eof

    expect(Emf::Emr::Parser.call(clean).diagnostics).to be_empty
  end
end
