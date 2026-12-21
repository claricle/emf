# frozen_string_literal: true

require "spec_helper"
require_relative "../../support/native_wmf"

RSpec.describe Eikogram::Emf::FontInventory do
  include NativeWmfSupport

  it "does not expose a top-level font inventory method" do
    expect(Eikogram::Emf).not_to respond_to(:font_inventory)
  end

  def fixture(name)
    Eikogram::Emf.parse_file(File.expand_path("../../fixtures/emf/#{name}.emf", __dir__))
  end

  def attributes(metafile)
    Eikogram::Emf::FontInventory.call(metafile).map(&:to_h)
  end

  it "groups repeated EMR font declarations with their file offsets" do
    expected = [
      { face_name: "Times New Roman", weight: 400, italic: false, charset: 0, status: :referenced,
        source: :emr_create_font_indirect_w, embedded: false,
        offsets: [59_972, 62_260, 64_552, 66_844, 69_136, 71_428, 75_848, 76_880, 77_888, 81_296, 82_328, 83_336, 88_304, 92_100] }
    ]
    expect(attributes(fixture("test-000"))).to eq(expected)
  end

  it "skips a recovered raw font record and keeps every valid declaration on either side" do
    path = File.expand_path("../../fixtures/emf-corrupted/bad_corrupted_2014-12-13-105759.emf", __dir__)
    metafile = Eikogram::Emf.parse_file(path)
    offsets = metafile.records.filter_map { |record| record.offset if record.type_id == 82 }
    expect(offsets.delete(99_368)).to eq(99_368)
    expect(offsets.size).to eq(107)
    expect(Eikogram::Emf::FontInventory.call(metafile).flat_map(&:offsets)).to match_array(offsets)
  end

  it "includes both EMR and UTF-16LE EMF+ family names from a text fixture" do
    metafile = fixture("test-182")
    original = Eikogram::Emf.serialize(metafile)
    expect(attributes(metafile)).to eq([
                                         { face_name: "Arial", weight: 400, italic: false, charset: 0, status: :referenced,
                                           source: :emr_create_font_indirect_w, embedded: false, offsets: [33_036] },
                                         { face_name: "ARIAL", weight: 400, italic: false, charset: nil, status: :referenced,
                                           source: :emf_plus_font, embedded: false, offsets: [32_860] }
                                       ])
    expect(Eikogram::Emf.serialize(metafile)).to eq(original)
  end

  it "keeps weight and italic variants separate" do
    entries = Eikogram::Emf::FontInventory.call(Eikogram::Emf.parse_file(File.expand_path("../../fixtures/emf-ea/EA-test-file-001.emf",
                                                                                          __dir__)))
    expected = [
      ["Carlito", 700, false, 1], ["Carlito", 0, false, 1], ["Calibri", 400, false, 0], ["Calibri", 700, true, 0]
    ]
    expect(entries.map { |entry| [entry.face_name, entry.weight, entry.italic, entry.charset] }).to eq(expected)
    expect(entries.last.offsets).to eq([2684, 4268, 6280, 9136])
  end

  it "decodes non-ASCII and surrogate pairs in an EMF+ font and maps style bits" do
    stream = fixture("test-182").emf_plus_stream
    handle = stream.records.find { |item| item.record.is_a?(Eikogram::Emf::EmfPlus::Records::Object) && item.record.object_type == 6 }
    name = "書体𝄞"
    bytes = name.encode("UTF-16LE").b
    data = [0xDBC01001, 12.0, 0, 3, 0, bytes.bytesize / 2].pack("VeV4") + bytes
    edited = stream.with_record(handle, handle.record.with(object_data: data)).to_metafile
    entry = Eikogram::Emf::FontInventory.call(Eikogram::Emf.parse(Eikogram::Emf.serialize(edited))).find { |font| font.charset.nil? }
    expect(entry).to have_attributes(face_name: name, weight: 700, italic: true, status: :referenced, offsets: [32_860],
                                     source: :emf_plus_font, embedded: false)
  end

  it "reports WMF declarations, preserving charset bytes and trimming at the first NUL" do
    name = "\xC0Face\0ignored".b.ljust(32, "\0")
    body = [12, 0, 0, 0, 700, 1, 0, 0, 204, 0, 0, 0, 0, name].pack("s<5C8a32")
    font = native_wmf_record(0x02FB, body)
    other_charset = body.dup
    other_charset.setbyte(13, 0)
    metafile = Eikogram::Emf.parse(native_wmf_bytes([font, font, native_wmf_record(0x02FB, other_charset)], capacity: 3))
    expect(attributes(metafile)).to eq([
                                         { face_name: "\xC0Face".b, weight: 700, italic: true, charset: 204, status: :referenced,
                                           source: :wmf_create_font_indirect, embedded: false, offsets: [18, 74] },
                                         { face_name: "\xC0Face".b, weight: 700, italic: true, charset: 0, status: :referenced,
                                           source: :wmf_create_font_indirect, embedded: false, offsets: [130] }
                                       ])
  end

  it "returns deeply frozen results without freezing the source font" do
    metafile = fixture("test-000")
    entries = Eikogram::Emf::FontInventory.call(metafile)
    expect { entries.clear }.to raise_error(FrozenError)
    expect { entries.first.weight = 700 }.to raise_error(FrozenError)
    expect { entries.first.face_name << " changed" }.to raise_error(FrozenError)
    expect { entries.first.offsets.clear }.to raise_error(FrozenError)
    source = metafile.records.find { |record| record.type_id == 82 }.wire.elw
    source = source.log_font if source.respond_to?(:log_font)
    source.weight = 700
    expect(Eikogram::Emf::FontInventory.call(metafile).first.weight).to eq(700)
    expect(entries.first.weight).to eq(400)
  end

  it "reports the source record kind and that no font program is embedded, for every record kind" do
    emr = Eikogram::Emf::FontInventory.call(fixture("test-000"))
    mixed = Eikogram::Emf::FontInventory.call(fixture("test-182"))
    expect((emr + mixed).map { |entry| [entry.source, entry.embedded] }.uniq)
      .to contain_exactly([:emr_create_font_indirect_w, false], [:emf_plus_font, false])
    expect(Eikogram::Emf::FontInventory::Entry.members).to include(:source, :embedded)
  end

  it "returns an empty frozen inventory when no fonts are declared" do
    metafile = Eikogram::Emf.parse(native_wmf_bytes([]))
    expect(Eikogram::Emf::FontInventory.call(metafile)).to eq([]).and be_frozen
  end
end
