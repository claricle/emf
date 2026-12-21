# frozen_string_literal: true

require "spec_helper"

# docs/canonical-serialization.adoc, "Header fields recomputed": with
# canonical: true the serializer recomputes nSize, nBytes, nRecords, nHandles
# and nDescription/offDescription from what it writes.
RSpec.describe Eikogram::Emf::Emr::Serializer, "canonical header" do
  records = Eikogram::Emf::Emr::Binary::Records
  adapter = Eikogram::Emf::Model::Emr::Records::WireAdapter

  let(:description) { "app\0img\0\0\0".encode(Encoding::UTF_16LE).b } # 10 chars, 20 bytes
  let(:gap) { "GAP!".b } # opaque header bytes after the description
  let(:pen) { [38, 28, 3, 0, 1, 0, 0xFF].pack("V7") } # EMR_CREATEPEN ihPen 3
  let(:select_pen) { [37, 12, 3].pack("V3") }
  let(:brush) { [39, 24, 5, 0, 0xFF00, 0].pack("V6") } # EMR_CREATEBRUSHINDIRECT ihBrush 5
  let(:select_stock) { [37, 12, 0x80000005].pack("V3") } # stock object: not in the table
  let(:eof) { [14, 20, 0, 0, 20].pack("V5") }
  let(:tail) { "TAIL".b } # after EMR_EOF: kept, not counted in nBytes

  # A 108-byte header whose counts all lie, with the description at 108.
  def header_bytes(n_bytes: 1, n_records: 99, n_handles: 40, description: self.description, trailing: gap)
    size = 108 + description.bytesize + trailing.bytesize
    Eikogram::Emf::Emr::Binary::Header.new(
      i_type: 1, n_size: size, d_signature: 0x464D4520, n_version: 0x10000,
      n_bytes: n_bytes, n_records: n_records, n_handles: n_handles,
      n_description: description.bytesize / 2, off_description: description.empty? ? 0 : 108,
      trailing: description + trailing
    ).to_binary_s
  end

  let(:input) { header_bytes + pen + select_pen + brush + select_stock + eof + tail }
  let(:parsed) { Eikogram::Emf::Emr::Parser.call(input) }

  def fields(bytes)
    { n_size: bytes.unpack1("V", offset: 4), n_bytes: bytes.unpack1("V", offset: 48),
      n_records: bytes.unpack1("V", offset: 52), n_handles: bytes.unpack1("v", offset: 56),
      n_description: bytes.unpack1("V", offset: 60), off_description: bytes.unpack1("V", offset: 64) }
  end

  def edited_header(header, description)
    attrs = %i[bounds frame signature version n_bytes n_records n_handles s_reserved n_description off_description
               n_pal_entries device_pixels device_mm cb_pixel_format off_pixel_format b_open_gl szl_micrometers
               n_size trailing].to_h { |name| [name, header.public_send(name)] }
    Eikogram::Emf::Model::Emr::Header.new(**attrs, description: description)
  end

  def metafile(header: parsed.header, records: parsed.records)
    Eikogram::Emf::Model::Metafile.new(format: parsed.format, header: header, records: records, trailing: parsed.trailing)
  end

  def serialize(model) = described_class.call(model, canonical: true)

  it "keeps the stored header values without canonical:" do
    expect(described_class.call(parsed)).to eq(input)
  end

  it "recomputes every lying count of an unedited model" do
    out = serialize(parsed)

    expect(fields(out)).to eq(n_size: 132, n_bytes: out.bytesize - tail.bytesize, n_records: 6, n_handles: 6,
                              n_description: 10, off_description: 108)
    expect(out.byteslice(4, 4)).to eq(input.byteslice(4, 4))
    expect(out.byteslice(68..)).to eq(input.byteslice(68..))
  end

  it "round-trips an already canonical stream byte for byte" do
    body = pen + select_pen + brush + select_stock + eof
    canonical = header_bytes(n_bytes: 132 + body.bytesize, n_records: 6, n_handles: 6) + body + tail

    expect(serialize(Eikogram::Emf::Emr::Parser.call(canonical))).to eq(canonical)
  end

  context "when records are added and removed and the description changes" do
    let(:added) do
      [adapter.new(wire: records::SelectObject.new(i_type: 37, n_size: 12, ih_object: 7)),
       adapter.new(wire: records::DeleteObject.new(i_type: 40, n_size: 12, ih_object: 7))]
    end
    let(:new_description) { "Edited by spec" }
    let(:encoded) { "Edited by spec\0\0".encode(Encoding::UTF_16LE).b } # NUL-terminated, padded to 4 bytes
    let(:edited) do
      kept = parsed.records.reject { |record| record.type_id.to_i == 39 } # drop the brush
      metafile(header: edited_header(parsed.header, new_description), records: [*kept.take(3), *added, kept.last])
    end
    let(:out) { serialize(edited) }

    it "writes each recomputed header field into the output bytes" do
      size = 108 + encoded.bytesize + gap.bytesize

      expect(fields(out)).to eq(n_size: size, n_bytes: out.bytesize - tail.bytesize, n_records: 7, n_handles: 8,
                                n_description: encoded.bytesize / 2, off_description: 108)
      expect(out.byteslice(108, encoded.bytesize)).to eq(encoded)
      expect(out.byteslice(108 + encoded.bytesize, gap.bytesize)).to eq(gap)
      expect(out.byteslice(size..)).to eq(pen + select_pen + select_stock + added.map(&:to_binary_s).join + eof + tail)
    end

    it "parses back to the edit and is idempotent" do
      reparsed = Eikogram::Emf::Emr::Parser.call(out)

      expect(reparsed.header.description).to eq(new_description)
      expect(reparsed.records.map { |record| record.type_id.to_i }).to eq([38, 37, 37, 37, 40, 14])
      expect(serialize(reparsed)).to eq(out)
    end
  end

  it "lowers nHandles when the record naming the highest index is removed" do
    kept = parsed.records.reject { |record| record.type_id.to_i == 39 }

    expect(fields(serialize(metafile(records: kept)))).to include(n_records: 5, n_handles: 4)
  end

  it "writes nHandles 1 when no record names an object" do
    eof_only = parsed.records.select { |record| record.type_id.to_i == 14 }

    expect(fields(serialize(metafile(records: eof_only)))).to include(n_records: 2, n_handles: 1)
  end

  it "drops a removed description and writes 0/0" do
    out = serialize(metafile(header: edited_header(parsed.header, "")))

    expect(fields(out)).to include(n_size: 108 + gap.bytesize, n_description: 0, off_description: 0)
    expect(out.byteslice(108, gap.bytesize)).to eq(gap)
  end

  it "appends a description to a header that had none" do
    bare = Eikogram::Emf::Emr::Parser.call(header_bytes(description: "".b, trailing: "".b) + eof)
    model = Eikogram::Emf::Model::Metafile.new(format: bare.format, header: edited_header(bare.header, "Hi"), records: bare.records)
    out = serialize(model)

    expect(fields(out)).to eq(n_size: 116, n_bytes: 116 + eof.bytesize, n_records: 2, n_handles: 1,
                              n_description: 4, off_description: 108)
    expect(Eikogram::Emf::Emr::Parser.call(out).header.description).to eq("Hi")
  end

  context "when the stored description starts right after the 88-byte fixed part" do
    let(:stored) { "Metafile\0Pic\0\0".encode(Encoding::UTF_16LE).b } # 14 chars, 28 bytes

    # A 116-byte header with the description at 88, as GDI writes without a header extension.
    let(:at88) do
      bytes = Eikogram::Emf::Emr::Binary::Header.new(i_type: 1, n_size: 88, d_signature: 0x464D4520, n_version: 0x10000,
                                                     n_records: 2, n_handles: 1, n_description: 14, off_description: 88,
                                                     trailing: stored).to_binary_s
      bytes[4, 4] = [bytes.bytesize].pack("V")
      bytes[48, 4] = [bytes.bytesize + eof.bytesize].pack("V")
      Eikogram::Emf::Emr::Parser.call(bytes + eof)
    end

    # nSize 89..99 and 101..107 cannot hold the fields they imply, so the parser rejects them.
    { "Hi" => 100, "abc" => 100, "Edited" => 108 }.each do |text, size|
      it "pads an edit to #{text.inspect} to the parseable nSize #{size}" do
        model = Eikogram::Emf::Model::Metafile.new(format: at88.format, header: edited_header(at88.header, text), records: at88.records)
        out = serialize(model)
        reparsed = Eikogram::Emf::Emr::Parser.call(out)

        expect(fields(out)).to include(n_size: size, off_description: 88, n_bytes: size + eof.bytesize)
        expect(reparsed.header.description).to eq(text)
        expect(serialize(reparsed)).to eq(out)
      end
    end
  end

  it "writes 0/0 for a description that lies outside the header record" do
    stray = header_bytes(description: "".b, trailing: "".b).b
    stray[60, 8] = [4, 400].pack("V2")
    out = serialize(Eikogram::Emf::Emr::Parser.call(stray + eof))

    expect(fields(out)).to include(n_size: 108, n_description: 0, off_description: 0)
  end

  it "refuses an object index that does not fit the uint16 nHandles" do
    big = adapter.new(wire: records::SelectObject.new(i_type: 37, n_size: 12, ih_object: 0x10000))

    expect { serialize(metafile(records: [big] + parsed.records)) }.to raise_error(Eikogram::Emf::SerializeError, /nHandles/)
  end
end
