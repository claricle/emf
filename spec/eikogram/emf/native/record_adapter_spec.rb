# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/native"
require "eikogram/emf/native/record_library"
require "eikogram/emf/native/record_adapter"
require_relative "../../../support/record_library_context"
require_relative "../../../support/backend_parity"
require_relative "../../../support/malformed_parity"
require "json"
require "open3"
require "rbconfig"

# The smallest object the serializer dispatch reads: a format and nothing else.
UnsupportedMetafile = Struct.new(:format)

# The record ABI backend beside the Ruby backend: whatever one does with an
# input, the other does too.
RSpec.describe Eikogram::Emf::Native::RecordAdapter do
  include_context "with record ABI library"

  root = File.expand_path("../../../..", __dir__)
  manifest = JSON.parse(File.read(File.join(root, "spec/fixtures/manifest.json")))

  subject(:adapter) { described_class.new(Eikogram::Emf::Native::RecordLibrary.new(record_library)) }

  let(:image) { Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf") }

  # Runs the block with `backend` selected through the public API's settings.
  def with_backend(backend)
    previous = ENV.to_h.slice("EMF_BACKEND", "EMF_NATIVE_LIBRARY")
    ENV["EMF_BACKEND"] = backend
    ENV["EMF_NATIVE_LIBRARY"] = record_library
    yield
  ensure
    %w[EMF_BACKEND EMF_NATIVE_LIBRARY].each { |key| ENV[key] = previous[key] }
  end

  # The canonical observation of one input under `backend`: parse, visitor,
  # serialization, reparse and file API.
  def observation(backend, bytes)
    with_backend(backend) { BackendParity::Observation.call(bytes) }
  end

  # The model under `backend`, or the error it raised for the input.
  def outcome(backend, bytes)
    with_backend(backend) { Eikogram::Emf.parse(bytes) }
  rescue StandardError => e
    e
  end

  describe "parsing what the framer accepts" do
    {
      "an EMF+ metafile" => "simple/image1.emf",
      "an EMF metafile" => "emf-ea/EA-test-file-001.emf",
      "a metafile with padding after EMR_EOF" => "emf/test-182.emf",
      "a placeable WMF" => "wmf/placeable-line.wmf",
      "a standard WMF" => "wmf/standard-line.wmf"
    }.each do |label, fixture|
      it "gives #{label} the Ruby backend's model, visitors, serialization and file API" do
        bytes = File.binread(File.join(root, "spec/fixtures", fixture))
        native = observation("native", bytes)
        ruby = observation("ruby", bytes)
        expect(native).to eq(ruby), BackendParity.differences(ruby, native).join(", ")
      end
    end

    it "builds each record at the offset and of the class the Ruby backend does" do
      metafile = adapter.parse(image)
      ruby = outcome("ruby", image)
      expect(metafile.format).to eq(:emf_plus)
      expect(metafile.records.map { |record| [record.wire_class, record.offset] })
        .to eq(ruby.records.map { |record| [record.wire_class, record.offset] })
      expect(Eikogram::Emf.serialize(metafile)).to eq(image)
    end

    it "keeps a record Ruby preserves as Raw, and reports it as Ruby does" do
      bytes = File.binread(File.join(root, "spec/fixtures/emf-corrupted/bad_corrupted_2014-12-02-215358.emf"))
      metafile = adapter.parse(bytes)
      ruby = outcome("ruby", bytes)
      expect(metafile.errors.map { |error| [error.offset, error.record_code, error.message] })
        .to eq(ruby.errors.map { |error| [error.offset, error.record_code, error.message] })
      expect(metafile.records.map(&:wire_class)).to eq(ruby.records.map(&:wire_class))
      expect(Eikogram::Emf.serialize(metafile)).to eq(bytes)
    end
  end

  describe "an input the framer refuses" do
    {
      "a record size below eight" => ->(image) { image.byteslice(0, 108) + [14, 0].pack("V*") + ("\0" * 8) },
      "a truncated record header" => ->(image) { image.byteslice(0, 108) + "abc".b },
      "a truncated record" => ->(image) { image.byteslice(0, image.bytesize - 5) },
      "a size that is not a multiple of four" => ->(image) { image.byteslice(0, 108) + [17, 13].pack("V2") + ("\0" * 5) }
    }.each do |label, build|
      it "hands #{label} to the Ruby parser and returns that parser's model" do
        bytes = build.call(image)
        expect { Eikogram::Emf::Native::RecordLibrary.new(record_library).document(bytes) { flunk "the framer accepted #{label}" } }
          .to raise_error(Eikogram::Emf::Native::RecordLibrary::Refused)
        native = with_backend("native") { MalformedParity.observe(bytes) }
        ruby = with_backend("ruby") { MalformedParity.observe(bytes) }
        expect(native).to eq(ruby), BackendParity.differences(ruby, native).join(", ")
      end
    end

    it "keeps the Ruby backend's outcome for every corrupt fixture of the corpus" do
      corrupt = manifest.fetch("fixtures").select { |entry| entry.fetch("path").start_with?("spec/fixtures/emf-corrupted/") }
      expect(corrupt.size).to eq(21)
      corrupt.each do |entry|
        bytes = File.binread(File.join(root, entry.fetch("path")))
        native = with_backend("native") { MalformedParity.observe(bytes) }
        ruby = with_backend("ruby") { MalformedParity.observe(bytes) }
        expect(native).to eq(ruby), "#{entry.fetch('path')}: #{BackendParity.differences(ruby, native).join(', ')}"
      end
    end

    it "raises the Ruby parser's error, with its evidence, when both reject the input" do
      cut = image.byteslice(0, 100)
      native = outcome("native", cut)
      ruby = outcome("ruby", cut)
      expect(native).to be_a(Eikogram::Emf::FormatError)
      expect([native.class, native.message, native.evidence&.check]).to eq([ruby.class, ruby.message, ruby.evidence&.check])
    end

    it "raises the Ruby parser's error for an unrecognised input" do
      expect { adapter.parse("invalid metafile".b) }
        .to raise_error(Eikogram::Emf::FormatError, "unrecognised format (first uint32=0x61766E69)")
    end
  end

  describe "serialization" do
    it "uses the Ruby writers, so a wire edited through the native model round trips as it does through Ruby" do
      outputs = %w[native ruby].map do |backend|
        metafile = outcome(backend, image)
        metafile.records.find { |record| record.type_id == 98 }.wire.mode = 2
        edited = Eikogram::Emf.serialize(metafile)
        [edited, outcome(backend, edited).records.find { |record| record.type_id == 98 }.wire.mode.to_i]
      end
      expect(outputs.first).to eq(outputs.last)
      expect(outputs.first.first).not_to eq(image)
    end

    it "refuses a format no writer has, as the Ruby backend does" do
      expect { adapter.serialize(UnsupportedMetafile.new(:unsupported)) }
        .to raise_error(Eikogram::Emf::SerializeError, "unknown format: :unsupported")
    end
  end

  describe "through the public API" do
    let(:script) do
      <<~SCRIPT
        require "json"
        require "eikogram/emf"
        bytes = File.binread("spec/fixtures/simple/image1.emf")
        parsed = Eikogram::Emf.parse(bytes)
        puts JSON.generate("backend" => Eikogram::Emf.backend, "adapter" => Eikogram::Emf::Native.backend.class.name,
                           "format" => parsed.format, "round_trip" => Eikogram::Emf.serialize(parsed) == bytes)
      SCRIPT
    end

    it "is what auto and native selection resolve to for the installed library" do
      stdout, stderr, status = Open3.capture3(
        { "EMF_BACKEND" => "auto", "EMF_NATIVE_LIBRARY" => record_library }, RbConfig.ruby, "-Ilib", "-e", script
      )
      expect(status.success?).to be(true), stderr
      expect(JSON.parse(stdout)).to eq("backend" => "native", "adapter" => "Eikogram::Emf::Native::RecordAdapter",
                                       "format" => "emf_plus", "round_trip" => true)
    end
  end
end
