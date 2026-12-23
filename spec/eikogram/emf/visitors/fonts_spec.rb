# frozen_string_literal: true

require "spec_helper"
require "json"
require "open3"
require "tmpdir"
require "fileutils"
require_relative "../../../support/native_wmf"

RSpec.describe Eikogram::Emf::Visitors::Fonts do
  include NativeWmfSupport

  def fixture(name)
    Eikogram::Emf.parse_file(File.expand_path("../../../fixtures/emf/#{name}.emf", __dir__))
  end

  def inventory(metafile)
    described_class.new.visit_all(metafile).entries
  end

  it "lists a WMF font with its creating and selecting record indexes, following object index reuse" do
    name = "Face".b.ljust(32, "\0")
    font = native_wmf_record(0x02FB, [12, 0, 0, 0, 700, 1, 0, 0, 204, 0, 0, 0, 0, name].pack("s<5C8a32"))
    pen = native_wmf_record(0x02FA, [0, 1, 0, 0, 0].pack("v5"))
    select = ->(index) { native_wmf_record(0x012D, [index].pack("v")) }
    delete = native_wmf_record(0x01F0, [1].pack("v"))
    metafile = Eikogram::Emf.parse(native_wmf_bytes([pen, font, select.call(1), select.call(0), delete, font, select.call(1)],
                                                    capacity: 3))
    expect(inventory(metafile).map(&:to_h)).to eq([
                                                    { face_name: "Face".b, height: 12, em_size: 12, weight: 700, italic: true,
                                                      charset: 204, source: :wmf_create_font_indirect,
                                                      created: [2, 6], used: [3, 7] }
                                                  ])
  end

  it "lists the EMF font with the records that select it" do
    expect(inventory(fixture("test-182")).first.to_h).to eq(
      face_name: "Arial", height: -1, em_size: 1, weight: 400, italic: false, charset: 0,
      source: :emr_create_font_indirect_w, created: [884], used: [885]
    )
  end

  it "lists the EMF+ font with its em size and the text record that draws with it" do
    entry = inventory(fixture("test-182")).last
    expect(entry).to have_attributes(face_name: "ARIAL", height: nil, weight: 400, italic: false, charset: nil,
                                     source: :emf_plus_font, created: [135], used: [136])
    expect(entry.em_size).to be_within(0.001).of(0.0118)
  end

  it "groups repeated declarations and the selects of each" do
    fonts = inventory(fixture("test-000"))
    expect(fonts.size).to eq(1)
    expect(fonts.first).to have_attributes(face_name: "Times New Roman", em_size: 13, created: include(78, 418))
    expect(fonts.first.used).to eq(fonts.first.created.map { |index| index + 1 })
  end

  describe "EMF+ fonts that differ only in em size" do
    # Turns the first EmfPlusObject of the fixture into a second Font object (id 5).
    def with_extra_font(em_size)
      stream = fixture("test-182").emf_plus_stream
      handle = stream.records.find { |item| item.record.is_a?(Eikogram::Emf::EmfPlus::Records::Object) }
      name = "ARIAL".encode("UTF-16LE").b
      data = [0xDBC01001, em_size, 0, 0, 0, name.bytesize / 2].pack("VeV4") + name
      edited = stream.with_record(handle, handle.record.with(flags: (6 << 8) | 5, object_data: data)).to_metafile
      Eikogram::Emf.parse(Eikogram::Emf.serialize(edited))
    end

    it "keeps one entry per em size with its own created records" do
      fonts = inventory(with_extra_font(24.0)).select { |entry| entry.source == :emf_plus_font }
      expect(fonts.size).to eq(2)
      big = fonts.find { |entry| entry.em_size > 1 }
      small = fonts.find { |entry| entry.em_size < 1 }
      expect(big.created.size).to eq(1)
      expect(small.created).to eq([135])
      expect(big.created).not_to include(135)
    end

    it "reports a non-finite em size as nil so --json can serialize it" do
      font = inventory(with_extra_font(Float::NAN)).find { |entry| entry.source == :emf_plus_font && entry.em_size.nil? }
      expect(font).not_to be_nil
      visitor = described_class.new.visit_all(with_extra_font(Float::INFINITY))
      expect { JSON.generate(visitor.to_h(utf8: true)) }.not_to raise_error
    end
  end

  describe "non-ASCII WMF face names" do
    let(:name) { "\x83\x65\xC0Face".b }
    let(:wmf) do
      font = native_wmf_record(0x02FB, [12, 0, 0, 0, 400, 0, 0, 0, 128, 0, 0, 0, 0, name.ljust(32, "\0")].pack("s<5C8a32"))
      native_wmf_bytes([font], capacity: 1)
    end

    it "keeps the charset bytes in to_h but returns UTF-8 names with utf8: true" do
      visitor = described_class.new.visit_all(Eikogram::Emf.parse(wmf))
      expect(visitor.to_h.first[:face_name]).to eq(name)
      utf8 = visitor.to_h(utf8: true).first[:face_name]
      expect(utf8.encoding).to eq(Encoding::UTF_8)
      expect(utf8).to be_valid_encoding
      expect { JSON.generate(visitor.to_h(utf8: true)) }.not_to raise_error
    end

    it "lists them from the fonts command in text and --json form" do
      FileUtils.mkdir_p(File.expand_path("../../../../tmp/scratch", __dir__))
      Dir.mktmpdir("fonts", File.expand_path("../../../../tmp/scratch", __dir__)) do |dir|
        path = File.join(dir, "font.wmf")
        File.binwrite(path, wmf)
        exe = File.expand_path("../../../../exe/eikogram-emf", __dir__)
        out, err, status = Open3.capture3("ruby", exe, "fonts", "--json", path)
        expect(status.exitstatus).to eq(0), err
        listed = JSON.parse(out)
        expect(listed.size).to eq(1)
        expect(listed.first).to include("source" => "wmf_create_font_indirect", "charset" => 128, "created" => [1])

        text, err, status = Open3.capture3("ruby", exe, "fonts", path)
        expect(status.exitstatus).to eq(0), err
        expect(text).to include("source=wmf_create_font_indirect", "created=[1]")
      end
    end
  end

  it "reports no fonts for a metafile without any" do
    visitor = described_class.new.visit_all(Eikogram::Emf.parse(native_wmf_bytes([])))
    expect(visitor.entries).to eq([])
    expect(visitor.to_s).to eq("No fonts")
  end

  it "prints one line per font" do
    expect(described_class.new.visit_all(fixture("test-182")).to_s.lines.size).to eq(2)
  end
end
