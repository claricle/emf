# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/emr/parser"
require_relative "../../../support/backend_parity"

# `call_framed` is the Ruby half of the record ABI backend: it builds the
# metafile from the type and size of every record, which the native library
# framed. It needs no library, so it runs everywhere.
RSpec.describe Eikogram::Emf::Emr::Parser, ".call_framed" do
  let(:image) { Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf") }

  # The framing of a well-framed metafile, read from the bytes alone: the type
  # and declared size of each record after the header, up to EMR_EOF.
  def framed(bytes)
    offset = bytes.unpack1("V", offset: 4)
    frames = []
    loop do
      type, size = bytes.unpack("VV", offset: offset)
      frames << [type, size]
      offset += size
      break if type == 14
    end
    frames
  end

  # Selects the Ruby backend for the block, whatever the environment says.
  def with_ruby_backend
    previous = ENV.to_h.slice("EMF_BACKEND", "EMF_NATIVE_LIBRARY")
    ENV["EMF_BACKEND"] = "ruby"
    ENV.delete("EMF_NATIVE_LIBRARY")
    yield
  ensure
    %w[EMF_BACKEND EMF_NATIVE_LIBRARY].each { |key| ENV[key] = previous[key] }
  end

  def observed(bytes, metafile)
    BackendParity::ParseSection.new(bytes).call(metafile)
  end

  it "builds the metafile `call` builds from the same bytes" do
    with_ruby_backend do
      framed_model = described_class.call_framed(image, framed(image))
      ruby_model = described_class.call(image)
      expect(observed(image, framed_model)).to eq(observed(image, ruby_model))
      expect(Eikogram::Emf.serialize(framed_model)).to eq(image)
    end
  end

  it "keeps the bytes after EMR_EOF as trailing, as `call` does" do
    bytes = Eikogram::Emf::SpecSupport::FixturePath.read_fixture("emf", "test-182.emf")
    with_ruby_backend do
      model = described_class.call_framed(bytes, framed(bytes))
      expect(model.trailing).to eq(described_class.call(bytes).trailing)
      expect(model.trailing).not_to be_empty
      expect(Eikogram::Emf.serialize(model)).to eq(bytes)
    end
  end

  it "reports a payload Ruby preserves as Raw with the same error, as `call` does" do
    bytes = Eikogram::Emf::SpecSupport::FixturePath.read_fixture("emf-corrupted", "bad_corrupted_2014-12-02-215358.emf")
    with_ruby_backend do
      model = described_class.call_framed(bytes, framed(bytes))
      expect(model.errors.map { |error| [error.offset, error.record_code, error.message] })
        .to eq(described_class.call(bytes).errors.map { |error| [error.offset, error.record_code, error.message] })
      expect(model.errors.length).to eq(1)
      expect(Eikogram::Emf.serialize(model)).to eq(bytes)
    end
  end

  it "keeps the EMF+ stream of the comment records, as `call` does" do
    with_ruby_backend do
      model = described_class.call_framed(image, framed(image))
      expect(model.format).to eq(:emf_plus)
      expect(model.emf_plus).to eq(described_class.call(image).emf_plus)
    end
  end

  it "raises the errors `call` raises for bytes that are not an EMF metafile" do
    # An unrecognised input, which the detector rejects, and a WMF header, which
    # the parser's own signature check rejects.
    wmf = [1, 9, 0x0300, 0, 0, 0, 3, 0].pack("v3VvVv2")
    ["invalid metafile".b, wmf].each do |bytes|
      with_ruby_backend do
        ruby = begin
          described_class.call(bytes)
        rescue StandardError => e
          e
        end
        framed_error = begin
          described_class.call_framed(bytes, [])
        rescue StandardError => e
          e
        end
        expect(ruby).to be_a(Eikogram::Emf::FormatError)
        expect([framed_error.class, framed_error.message]).to eq([ruby.class, ruby.message])
      end
    end
  end

  it "raises, rather than guessing, where the framing it is given does not fit the bytes" do
    # The closing record is cut by four bytes and one more record follows, which
    # leaves the next record's header short.
    frames = framed(image)[0...-1] + [[14, 16], [14, 20]]
    with_ruby_backend do
      expect { described_class.call_framed(image, frames) }
        .to raise_error(Eikogram::Emf::Error, /the framer and Ruby disagree on the record at offset/)
    end
  end
end
