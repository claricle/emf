# frozen_string_literal: true

require "spec_helper"
require_relative "../../support/native_library_context"
require_relative "../../support/native_wmf"
require_relative "conformance/support/emf_plus_builder"

# Complements unsupported_record_diagnostics_spec.rb (plural), which already covered WMF and EMF+
# preserved records, their offsets and the spec-defined-but-undecoded EMF+ types. This file adds what
# that one lacks: the EMR case, and the typed :unsupported_record kind with format and citation.
#
# One unknown record type per format yields exactly one :unsupported_record diagnostic carrying the
# type code and the file offset; the bytes still round-trip. Each case runs on the Ruby backend and
# on the native backend, so the result does not depend on which one the default `auto` picks.
RSpec.describe "Unknown record diagnostics (one per format)" do
  include NativeWmfSupport

  # Diagnostic#format is a reader; naming an unknown record must not fall into Kernel#format.
  describe Eikogram::Emf::Model::Diagnostic do
    {
      emf: [0x7FFF0001, "UNKNOWN(0x7FFF0001)"],
      wmf: [0x80FE, "WMF_UNKNOWN(0x80FE)"],
      emf_plus: [0x7FFF, "EMFPLUS_UNKNOWN(0x7FFF)"]
    }.each do |format, (code, name)|
      it "names an unknown #{format} record type" do
        diagnostic = described_class.new(format: format, record_index: 1, record_code: code, byte_offset: 0,
                                         disposition: :preserved_raw, kind: :unsupported_record)

        expect(diagnostic.record_type).to eq(name)
        expect(diagnostic.format).to eq(format)
      end
    end
  end

  let(:crafted) { Eikogram::Emf::SpecSupport::CraftedEmf }
  let(:plus) { Eikogram::Emf::SpecSupport::EmfPlusBuilder }
  let(:wmf_known) { native_wmf_record(0x0214, [3, 7].pack("s<2")) }
  let(:emf_bytes) { crafted.build(records: [crafted.record(0x7FFF0001, "abcd".b)]) }
  let(:wmf_bytes) { native_wmf_bytes([wmf_known, native_wmf_record(0x80FE, "abcd")], placeable: true) }
  let(:plus_header) { plus.header }
  let(:emf_plus_bytes) do
    crafted.build(records: [plus.comment(plus_header, plus.record(0x7FFF, body: "abcd"), plus.eof)])
  end
  # Placeable key block (22) + standard header (18), then the records before the unknown one.
  let(:wmf_offset) { 22 + 18 + wmf_known.bytesize }
  # EMR header, then the comment's type, size, cbData and "EMF+" identifier (16), then the records before it.
  let(:emf_plus_offset) { crafted::HEADER_SIZE + 16 + plus_header.bytesize }

  def parse_with(backend, bytes, library = nil)
    previous = ENV.to_h.slice("EMF_BACKEND", "EMF_NATIVE_LIBRARY")
    ENV["EMF_BACKEND"] = backend
    ENV["EMF_NATIVE_LIBRARY"] = library
    Eikogram::Emf.parse(bytes)
  ensure
    %w[EMF_BACKEND EMF_NATIVE_LIBRARY].each { |key| ENV[key] = previous[key] }
  end

  def expect_single(metafile, bytes, index:, code:, offset:, type:, format:)
    expect(metafile.diagnostics.map(&:to_h)).to eq(
      [{ record_index: index, record_code: code, record_type: type, byte_offset: offset, disposition: :preserved_raw }]
    )
    # A pipeline filters on the kind; it carries the format and the spec citation.
    typed = metafile.diagnostics.select { |diagnostic| diagnostic.kind == :unsupported_record }
    expect(typed.length).to eq(1)
    expect(typed.first).to have_attributes(format: format, record_code: code, byte_offset: offset)
    expect(typed.first.citation).to match(/\AMS-#{format.to_s.delete('_').upcase}\b.*RecordType Enumeration\z/)
    expect(Eikogram::Emf.serialize(metafile)).to eq(bytes)
  end

  def self.each_backend(&block)
    context "with the ruby backend" do
      define_method(:parse) { |bytes| parse_with("ruby", bytes) }
      class_exec(&block)
    end

    context "with the native backend" do
      include_context "with native library"

      define_method(:parse) { |bytes| parse_with("native", bytes, library) }
      class_exec(&block)
    end
  end

  each_backend do
    it "reports an unknown EMR record type" do
      expect_single(parse(emf_bytes), emf_bytes, index: 1, code: 0x7FFF0001, offset: crafted::HEADER_SIZE,
                                                 type: "UNKNOWN(0x7FFF0001)", format: :emf)
    end

    # recovery.bin: record 1 has the unknown type 0xDEADBEEF; records 2 and 3 are known types that fail to parse.
    it "types only the unknown record, not a known record preserved because it failed to parse" do
      bytes = File.binread(Eikogram::Emf::SpecSupport::FixturePath.fixture("diagnostics", "recovery.bin"))
      preserved = parse(bytes).diagnostics.select { |diagnostic| diagnostic.disposition == :preserved_raw }
      typed, failed = preserved.partition(&:unsupported_record?)

      expect(typed.map { |diagnostic| [diagnostic.record_index, diagnostic.record_code] }).to eq([[1, 0xDEADBEEF]])
      expect(typed.first.citation).to eq("MS-EMF 2.1.1 RecordType Enumeration")
      expect(failed.map(&:record_type)).to eq(%w[EMR_POLYGON EMR_SETBKCOLOR])
      expect(failed.map(&:kind)).to all(be_nil)
      expect(failed.map(&:citation)).to all(be_nil)
    end

    it "reports an unknown WMF record function" do
      expect_single(parse(wmf_bytes), wmf_bytes, index: 2, code: 0x80FE, offset: wmf_offset,
                                                 type: "WMF_UNKNOWN(0x80FE)", format: :wmf)
    end

    # Wmf::Recovery keeps a text record with a negative StringLength verbatim (reason 1003). Its function has a
    # decoder, so it failed to parse: preserved_raw, but not typed as an unsupported record.
    {
      "META_TEXTOUT" => [0x0521, [-1, 3, 7].pack("s<3")],
      "META_EXTTEXTOUT" => [0x0A32, [3, 7, -1, 0].pack("s<4")]
    }.each do |name, (function, body)|
      it "does not type a #{name} kept verbatim because its text length is negative" do
        bytes = native_wmf_bytes([native_wmf_record(function, body)])
        metafile = parse(bytes)

        expect(metafile.diagnostics.map(&:to_h)).to eq(
          [{ record_index: 1, record_code: function, record_type: name, byte_offset: 18, disposition: :preserved_raw }]
        )
        expect(metafile.diagnostics.first).to have_attributes(kind: nil, citation: nil, format: :wmf)
        expect(metafile.errors.map(&:message)).to include(/negative text length/)
        expect(Eikogram::Emf.serialize(metafile)).to eq(bytes)
      end
    end

    it "reports an unknown EMF+ record type" do
      expect_single(parse(emf_plus_bytes), emf_plus_bytes, index: 1, code: 0x7FFF, offset: emf_plus_offset,
                                                           type: "EMFPLUS_UNKNOWN(0x7FFF)", format: :emf_plus)
    end
  end
end
