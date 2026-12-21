# frozen_string_literal: true

require "spec_helper"
require_relative "../../support/emf_plus_generated_fixtures"

RSpec.describe Eikogram::Emf::TextInventory do
  def fixtures = Eikogram::Emf::SpecSupport::EmfPlusGeneratedFixtures

  def no_rect = 0x100

  def small_chars = 0x200

  def utf16(text) = text.encode("UTF-16LE").b

  def pad4(bytes) = bytes + ("\0" * (-bytes.bytesize % 4))

  def font_record(handle, name)
    face = utf16(name).ljust(64, "\0")
    body = [handle].pack("V") + [-12, 0, 0, 0, 400].pack("l<5") + ([0] * 8).pack("C8") + face
    [82, body.bytesize + 8].pack("V2") + body
  end

  def select_record(handle) = [37, 12, handle].pack("V3")

  def delete_record(handle) = [40, 12, handle].pack("V3")

  def ext_text_out_w(units)
    string = pad4(units.pack("v*"))
    head = [84, 60 + string.bytesize, 0, 0, 0, 0, 1, 1.0, 1.0, 0, 0, units.size, 60, no_rect, 0]
    head.pack("V2l<4Ve2l<2V4") + string
  end

  def small_text_out(bytes, options)
    data = pad4(bytes)
    head = [108, 36 + data.bytesize, 5, 6, bytes.bytesize / (options.nobits?(0x200) ? 2 : 1), options, 1, 1.0, 1.0]
    head.pack("V2l<2V3e2") + data
  end

  def emr_file(*records)
    body = records.join.b + fixtures::EOF_RECORD
    fixtures.header_bytes(88 + body.bytesize, records.size + 2) + body
  end

  def inventory(bytes) = described_class.call(Eikogram::Emf.parse(bytes))

  describe "EMR text records" do
    let(:file) do
      emr_file(font_record(1, "Arial"), select_record(1),
               ext_text_out_w("Hello".codepoints),
               small_text_out("Hi".b, no_rect | small_chars),
               small_text_out(utf16("Wide"), no_rect))
    end

    it "decodes ExtTextOutW with the selected font and the record offset" do
      entry = inventory(file).find { |item| item.kind == :ext_text_out_w }
      expect(entry).to have_attributes(text: "Hello", offset: 88 + 104 + 12, diagnostics: [])
      expect(entry.font).to have_attributes(handle: 1, face_name: "Arial")
    end

    it "decodes one-byte and two-byte SmallTextOut strings" do
      texts = inventory(file).select { |item| item.kind == :small_text_out }.map(&:text)
      expect(texts).to eq(%w[Hi Wide])
    end

    it "reads ETO_SMALL_CHARS bytes 0x80-0x9F as Windows-1252, the same text as the record" do
      parsed = Eikogram::Emf.parse(emr_file(small_text_out("\x80\x9Fa".b, no_rect | small_chars)))
      entry = described_class.call(parsed).first
      expect(entry).to have_attributes(text: "€Ÿa", diagnostics: [])
      expect(entry.text).to eq(parsed.records.find { |record| record.type_id == 108 }.wire.text)
    end

    it "still reports an embedded NUL byte in ETO_SMALL_CHARS text" do
      entry = inventory(emr_file(small_text_out("A\0B".b, no_rect | small_chars))).first
      expect(entry.diagnostics.map(&:code)).to eq([:embedded_nul])
    end

    it "reports lone surrogates as diagnostics and keeps the replacement text" do
      entry = inventory(emr_file(ext_text_out_w([0x41, 0xD800, 0x42]))).first
      expect(entry.text).to eq("A�B")
      expect(entry.font).to be_nil
      expect(entry.diagnostics).to contain_exactly(have_attributes(code: :unpaired_surrogate, byte_offset: 2))
    end

    it "reports an embedded NUL from a SmallTextOut" do
      entry = inventory(emr_file(small_text_out("A\0\0\0B\0".b, no_rect))).first
      expect(entry.diagnostics.map(&:code)).to eq([:embedded_nul])
    end

    it "stops using a font after it is deleted and keeps a stock font without a name" do
      bytes = emr_file(font_record(2, "Courier"), select_record(2), delete_record(2),
                       select_record(0x8000000D), ext_text_out_w([0x41]))
      entry = inventory(bytes).first
      expect(entry.font).to have_attributes(handle: 0x8000000D, face_name: nil)
    end

    it "restores the font selected before SaveDC after RestoreDC" do
      save = [33, 8].pack("V2")
      restore = [34, 12, -1].pack("VVl<")
      bytes = emr_file(font_record(1, "Arial"), select_record(1), save, font_record(2, "Courier"),
                       select_record(2), ext_text_out_w([0x41]), restore, ext_text_out_w([0x42]))
      fonts = inventory(bytes).map { |entry| entry.font.face_name }
      expect(fonts).to eq(%w[Courier Arial])
    end

    it "has no font after RestoreDC when none was selected before SaveDC" do
      bytes = emr_file(font_record(1, "Arial"), [33, 8].pack("V2"), font_record(2, "Courier"), select_record(2),
                       [34, 12, -1].pack("VVl<"), ext_text_out_w([0x41]))
      expect(inventory(bytes).first.font).to be_nil
    end

    it "reports an ExtTextOutW whose nChars exceeds its data as a :truncated entry" do
      [5000, 0xFFFFFFFF].each do |count|
        record = ext_text_out_w([0x41])
        record[44, 4] = [count].pack("V")
        entries = inventory(emr_file(font_record(1, "Arial"), select_record(1), record))
        expect(entries.size).to eq(1)
        expect(entries.first).to have_attributes(kind: :ext_text_out_w, text: nil)
        expect(entries.first.font).to have_attributes(face_name: "Arial")
        expect(entries.first.diagnostics).to contain_exactly(have_attributes(code: :truncated))
      end
    end

    it "returns a frozen list of frozen entries" do
      entries = inventory(file)
      expect(entries).to be_frozen
      expect(entries.first).to be_frozen
      expect(entries.first.diagnostics).to be_frozen
    end
  end

  describe "EMF+ text records" do
    def font_object(id, name)
      data = pad4([0xDBC01001, 12.0, 0, 0, 0, name.size].pack("VeV4") + utf16(name))
      fixtures.object_record(6, id, data)
    end

    def draw_string(font_id, units)
      body = [0, 0, units.size].pack("V3") + [0, 0, 10, 10].pack("e4") + units.pack("v*")
      fixtures.record(0x401C, body, flags: 0x8000 | font_id)
    end

    it "decodes DrawString with its font object and a clean diagnostics list" do
      entry = inventory(fixtures.single_comment(font_object(3, "Arial"), draw_string(3, "Hi".codepoints))).first
      expect(entry).to have_attributes(kind: :emf_plus_draw_string, text: "Hi", diagnostics: [])
      expect(entry.font).to have_attributes(handle: 3, face_name: "Arial")
    end

    it "reports a lone surrogate in DrawString" do
      units = [0x48, 0xDC00]
      entry = inventory(fixtures.single_comment(font_object(3, "Arial"), draw_string(3, units))).first
      expect(entry.text).to eq("H�")
      expect(entry.diagnostics).to contain_exactly(have_attributes(code: :unpaired_surrogate, byte_offset: 2))
    end

    it "reports a truncated DrawString (kept as an unknown record) with a :truncated diagnostic" do
      body = [0, 0, 50].pack("V3") + [0, 0, 10, 10].pack("e4") + [0x41, 0x42].pack("v*")
      entries = inventory(fixtures.single_comment(fixtures.record(0x401C, body, flags: 0x8000 | 9)))
      expect(entries.size).to eq(1)
      expect(entries.first).to have_attributes(kind: :emf_plus_draw_string, text: nil)
      expect(entries.first.font).to have_attributes(handle: 9, face_name: nil)
      expect(entries.first.diagnostics).to contain_exactly(have_attributes(code: :truncated))
    end

    it "returns the text of a DrawDriverString only under CmapLookup" do
      glyphs = [0x48, 0x69]
      body = lambda do |options|
        [0, options, 0, 2].pack("V4") + glyphs.pack("v*") + [0, 0, 1, 1].pack("e4")
      end
      bytes = fixtures.single_comment(fixtures.record(0x4036, body.call(1), flags: 0x8000),
                                      fixtures.record(0x4036, body.call(0), flags: 0x8000))
      entries = inventory(bytes)
      expect(entries.map(&:kind)).to eq(%i[emf_plus_draw_driver_string] * 2)
      expect(entries.map(&:text)).to eq(["Hi", nil])
    end
  end

  it "returns an empty list for a file without text" do
    expect(inventory(emr_file)).to eq([])
  end
end
