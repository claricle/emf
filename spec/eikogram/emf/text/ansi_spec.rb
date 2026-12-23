# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/text/charset_walk"
require_relative "../../../support/native_wmf"
require_relative "../../../support/font_record_helpers"

RSpec.describe Eikogram::Emf::Text::Ansi do
  describe ".decode" do
    it "decodes bytes with the code page of the charset" do
      result = described_class.decode("\xCF\xF0\xE8".b, 204)
      expect(result.to_h).to eq(string: "При", encoding: Encoding::Windows_1251, diagnostics: [])
    end

    it "decodes double-byte Shift_JIS text" do
      expect(described_class.decode("日本".encode("Windows-31J").b, 128).string).to eq("日本")
    end

    it "decodes VIETNAMESE_CHARSET text, which Ruby has no Windows-1258 converter for" do
      result = described_class.decode("Vi\xEA\xF2t \x80\xD5\xFE".b, 163)
      expect(result.to_h).to eq(string: "Việt €Ơ₫", encoding: Encoding::Windows_1258, diagnostics: [])
    end

    it "reports the bytes Windows-1258 leaves undefined" do
      result = described_class.decode("A\x81\x8A\x9E".b, 163)
      expect(result.string).to eq("A���")
      expect(result.diagnostics.map(&:to_h)).to eq([1, 2, 3].map { |offset| { code: :unmappable_byte, byte_offset: offset } })
    end

    it "keeps symbol-charset text as bytes" do
      result = described_class.decode("\xF0\x41".b, 2)
      expect(result.string).to eq("\xF0\x41".b)
      expect(result.string.encoding).to eq(Encoding::BINARY)
      expect(result.diagnostics).to eq([])
    end

    it "replaces an unmappable byte and reports its offset" do
      result = described_class.decode("A\x81B".b, 0)
      expect(result.string).to eq("A�B")
      expect(result.diagnostics.map(&:to_h)).to eq([{ code: :unmappable_byte, byte_offset: 1 }])
    end

    it "reports an invalid double-byte lead at its offset" do
      result = described_class.decode("A\x81".b, 128)
      expect(result.string).to eq("A�")
      expect(result.diagnostics.map(&:to_h)).to eq([{ code: :unmappable_byte, byte_offset: 1 }])
    end

    it "falls back to Windows-1252 with a diagnostic when no font is selected" do
      result = described_class.decode("caf\xE9".b, nil)
      expect(result.to_h).to eq(string: "café", encoding: Encoding::Windows_1252,
                                diagnostics: [Eikogram::Emf::Text::Ansi::Problem.new(code: :no_font_selected)])
    end

    it "gives no fallback diagnostic for an empty string, with no font or an unknown charset" do
      expect(described_class.decode("".b, nil).to_h).to eq(string: "", encoding: Encoding::Windows_1252, diagnostics: [])
      expect(described_class.decode("".b, 99).diagnostics).to eq([])
    end

    it "falls back to Windows-1252 with a diagnostic for an unknown charset" do
      result = described_class.decode("A".b, 99)
      expect(result.string).to eq("A")
      expect(result.diagnostics.map(&:code)).to eq([:unknown_charset])
    end
  end
end

RSpec.describe Eikogram::Emf::Text::CharsetWalk do
  include NativeWmfSupport
  include FontRecordHelpers

  def header_bytes
    bytes = File.binread(Eikogram::Emf::SpecSupport::FixturePath.fixture("simple", "image1.emf"))
    bytes.byteslice(0, bytes.byteslice(4, 4).unpack1("V"))
  end

  def emf(*records)
    Eikogram::Emf.parse(header_bytes + records.join + [14, 20, 0, 16, 20].pack("V5"))
  end

  def emf_font(index, charset)
    body = log_font_bytes
    body.setbyte(23, charset)
    [82, body.bytesize + 12, index].pack("V3") + body
  end

  def emr(type, *values)
    [type, 8 + (values.size * 4), *values].pack("V*")
  end

  # EMR_EXTTEXTOUTA with the string right after the fixed fields (offset 76).
  def ext_text_out_a(bytes)
    body = bytes.ljust((bytes.bytesize + 3) & ~3, "\0")
    fixed = ([0] * 4).pack("V4") + [1, 0, 0, 0, 0, bytes.bytesize, 76, 0].pack("V8") + ([0] * 4).pack("V4") + [0].pack("V")
    [83, 8 + fixed.bytesize + body.bytesize].pack("V2") + fixed + body
  end

  def wmf_font(charset)
    native_wmf_record(0x02FB, [12, 0, 0, 0, 400, 0, 0, 0, charset, 0, 0, 0, 0, "Face".b.ljust(32, "\0")].pack("s<5C8a32"))
  end

  def wmf_text_out(bytes)
    native_wmf_record(0x0521, [bytes.bytesize].pack("s<") + bytes.ljust(bytes.bytesize + (bytes.bytesize & 1), "\0") +
                              [10, 20].pack("s<2"))
  end

  def wmf_pen = native_wmf_record(0x02FA, [0, 1, 0, 0].pack("vs<2V"))
  def wmf_object(function, index) = native_wmf_record(function, [index].pack("v"))

  def summary(metafile)
    described_class.call(metafile).map { |entry| [entry.charset, entry.result.string, entry.result.diagnostics.map(&:code)] }
  end

  let(:russian) { "Привет".encode("Windows-1251").b }
  let(:greek) { "Γειά".encode("Windows-1253").b }

  it "decodes EMR_EXTTEXTOUTA with the charset of the selected RUSSIAN_CHARSET font" do
    metafile = emf(emf_font(1, 204), emr(37, 1), ext_text_out_a(russian))
    entries = described_class.call(metafile)

    expect(entries.size).to eq(1)
    expect(entries.first.charset).to eq(204)
    expect(entries.first.result.string).to eq("Привет")
    expect(entries.first.result.diagnostics).to eq([])
    expect(entries.first.record.wire.text).to eq(russian.dup.force_encoding("Windows-1252").encode("UTF-8"))
    expect(entries).to be_frozen
  end

  it "decodes WMF META_TEXTOUT with the charset of the selected GREEK_CHARSET font" do
    metafile = Eikogram::Emf.parse(native_wmf_bytes([wmf_font(161), wmf_object(0x012D, 0), wmf_text_out(greek)]))
    entries = described_class.call(metafile)

    expect(summary(metafile)).to eq([[161, "Γειά", []]])
    expect(entries.first.record.text.b).to eq(greek)
  end

  it "falls back to Windows-1252 with a diagnostic when no font is selected" do
    expect(summary(emf(ext_text_out_a("caf\xE9".b)))).to eq([[nil, "café", [:no_font_selected]]])
  end

  it "gives no diagnostic for an empty EMR_EXTTEXTOUTA (nChars 0, e.g. an ETO_OPAQUE fill) before any font" do
    expect(summary(emf(ext_text_out_a("".b), ext_text_out_a("caf\xE9".b))))
      .to eq([[nil, "", []], [nil, "café", [:no_font_selected]]])
  end

  it "reports unmappable bytes in the selected font's code page" do
    expect(summary(emf(emf_font(1, 161), emr(37, 1), ext_text_out_a("A\x81B".b))))
      .to eq([[161, "A�B", [:unmappable_byte]]])
  end

  it "restores the selected font on EMR_RESTOREDC and follows stock fonts" do
    metafile = emf(emf_font(1, 204), emf_font(2, 161), emr(37, 1), emr(33), emr(37, 2),
                   ext_text_out_a(greek), emr(34, -1), ext_text_out_a(russian),
                   emr(37, 0x8000_000D), ext_text_out_a("caf\xE9".b))
    expect(summary(metafile)).to eq([[161, "Γειά", []], [204, "Привет", []], [0, "café", []]])
  end

  it "ignores a selection of a deleted EMF font slot" do
    metafile = emf(emf_font(1, 204), emr(40, 1), emr(37, 1), ext_text_out_a("caf\xE9".b))
    expect(summary(metafile)).to eq([[nil, "café", [:no_font_selected]]])
  end

  it "allocates WMF object slots to every object, reuses freed slots and restores on META_RESTOREDC" do
    records = [wmf_pen, wmf_font(161), wmf_object(0x012D, 0), wmf_object(0x012D, 1), native_wmf_record(0x001E, ""),
               wmf_object(0x01F0, 0), wmf_font(204), wmf_object(0x012D, 0), wmf_text_out(russian),
               native_wmf_record(0x0127, [-1].pack("s<")), wmf_text_out(greek)]
    metafile = Eikogram::Emf.parse(native_wmf_bytes(records, capacity: 3))
    expect(summary(metafile)).to eq([[204, "Привет", []], [161, "Γειά", []]])
  end
end
