# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/native"
require "eikogram/emf/native/record_library"
require_relative "../../../support/record_library_context"
require "fiddle"

RSpec.describe Eikogram::Emf::Native::RecordLibrary do
  include_context "with record ABI library"

  subject(:library) { described_class.new(record_library) }

  let(:image) { Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf") }

  # The framing Ruby reads from the bytes: each record's type and declared size.
  def ruby_framing(bytes)
    previous = ENV.to_h.slice("EMF_BACKEND", "EMF_NATIVE_LIBRARY")
    ENV["EMF_BACKEND"] = "ruby"
    ENV.delete("EMF_NATIVE_LIBRARY")
    Eikogram::Emf.parse(bytes).records.map { |record| [record.type_id.to_i, bytes.unpack1("V", offset: record.offset + 4)] }
  ensure
    %w[EMF_BACKEND EMF_NATIVE_LIBRARY].each { |key| ENV[key] = previous[key] }
  end

  describe "#version" do
    it "is the version of the eikogram-emf crate the library wraps" do
      expect(library.version).to match(/\A\d+\.\d+\.\d+\z/)
    end
  end

  describe "#document" do
    it "yields a live handle and answers the format the document was parsed as" do
      {
        "simple/image1.emf" => :emf_plus,
        "emf-ea/EA-test-file-001.emf" => :emf,
        "wmf/placeable-line.wmf" => :wmf,
        "wmf/standard-line.wmf" => :wmf
      }.each do |fixture, format|
        bytes = Eikogram::Emf::SpecSupport::FixturePath.read_fixture(*fixture.split("/"))
        library.document(bytes) { |handle| expect(library.kind(handle)).to eq(format) }
      end
    end

    it "raises Refused, a FormatError carrying the library's reason, for input it cannot frame" do
      expect { library.document("invalid metafile".b) { flunk "no document is yielded" } }
        .to raise_error(Eikogram::Emf::Native::RecordLibrary::Refused, /signature/)
    end

    it "raises Refused, in the library's words, for a truncated header the Ruby parser also rejects" do
      cut = image.byteslice(0, 100)
      expect { library.document(cut) { flunk "no document is yielded" } }
        .to raise_error(Eikogram::Emf::FormatError, /100 available/)
    end

    it "answers no document for an empty input" do
      expect { library.document("".b) { flunk "no document is yielded" } }
        .to raise_error(Eikogram::Emf::FormatError)
    end
  end

  describe "#frames" do
    it "is the type and size Ruby reads from the bytes, record for record" do
      library.document(image) { |handle| expect(library.frames(handle)).to eq(ruby_framing(image)) }
    end

    it "keeps the full 32 bits of a record type" do
      bytes = image.dup
      # The record after the header keeps its size; only its declared type changes.
      offset = image.unpack1("V", offset: 4)
      bytes[offset, 4] = [0xD4D4_D4D6].pack("V")
      library.document(bytes) do |handle|
        expect(library.frames(handle).first).to eq([0xD4D4_D4D6, image.unpack1("V", offset: offset + 4)])
      end
    end

    it "reports no records for a handle that is not a document" do
      expect(library.frames(Fiddle::Pointer.new(0))).to eq([])
    end
  end

  describe "#record_payload" do
    it "is what follows each record's framing fields in the input" do
      offset = image.unpack1("V", offset: 4)
      library.document(image) do |handle|
        library.frames(handle).each_with_index do |(_type, size), index|
          expect(library.record_payload(handle, index)).to eq(image.byteslice(offset + 8, size - 8))
          offset += size
        end
      end
    end
  end

  describe "#serialize" do
    it "writes the document back as the bytes it was parsed from" do
      library.document(image) { |handle| expect(library.serialize(handle)).to eq(image) }
    end
  end
end
