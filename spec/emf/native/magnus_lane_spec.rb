# frozen_string_literal: true

require "spec_helper"
require "digest"
require "json"
require "open3"
require "rbconfig"
require_relative "../../support/native_library_context"

# The in-gem lane: Emf::NativeEngine (ext/emf_native) behind the same Adapter and
# hydrators the Fiddle lane uses. Every example skips when the extension is not
# compiled (a source checkout without cargo), and the engine reports its own ABI
# so a stale extension answers "absent" instead of half-working.
RSpec.describe "Emf magnus lane" do
  def with_backend(name)
    previous = ENV.fetch("EMF_BACKEND", nil)
    ENV["EMF_BACKEND"] = name
    yield
  ensure
    previous ? ENV["EMF_BACKEND"] = previous : ENV.delete("EMF_BACKEND")
  end

  # What the lane must reproduce: the public model, record for record. EMF records
  # carry a typed wire; WMF records are plain model records.
  def summary(metafile)
    records = metafile.records.map do |record|
      wire = record.wire.class.name if record.is_a?(Emf::Model::Emr::Records::WireAdapter)
      [record.type_id.to_i, record.offset, record.class.name, wire]
    end
    { format: metafile.format, records: records,
      errors: metafile.errors.map { |error| [error.class.name, error.message] },
      trailing: metafile.trailing,
      serialized: Digest::SHA256.hexdigest(Emf.serialize(metafile)) }
  end

  def parity(path)
    bytes = Emf::SpecSupport::FixturePath.read_fixture(*path)
    ruby = with_backend("ruby") { summary(Emf.parse(bytes)) }
    native = with_backend("native") { summary(Emf.parse(bytes)) }
    expect(native).to eq(ruby)
    expect(native.fetch(:serialized)).to eq(Digest::SHA256.hexdigest(bytes))
    native
  end

  describe "Emf::Native::Engine" do
    it "answers the ABI version its loader was written against, and only when compiled" do
      skip "the magnus engine is not compiled (rake compile)" unless Emf::Native::Engine.available?

      expect(Emf::Native::Engine.resolve.abi_version).to eq(1)
    end

    it "is preferred over the Fiddle lane, which is never even loaded" do
      skip "the magnus engine is not compiled (rake compile)" unless Emf::Native::Engine.available?

      script = <<~SCRIPT
        require "json"
        require "emf"
        bytes = File.binread("spec/fixtures/simple/image1.emf")
        parsed = Emf.parse(bytes)
        puts JSON.generate("backend" => Emf.backend.to_s, "round_trip" => Emf.serialize(parsed) == bytes,
                           "engine" => Emf::Native::Engine.available?, "fiddle" =>
                             $LOADED_FEATURES.any? { |feature| feature.end_with?("fiddle.rb") })
      SCRIPT
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-Ilib", "-e", script)
      expect(status.success?).to be(true), stderr
      expect(JSON.parse(stdout)).to eq("backend" => "native", "round_trip" => true, "engine" => true, "fiddle" => false)
    end

    it "keeps the Fiddle lane answerable when the engine is switched off" do
      skip "set EMF_TEST_NATIVE_LIBRARY to run native specs" unless ENV.key?("EMF_TEST_NATIVE_LIBRARY")

      script = <<~SCRIPT
        require "json"
        require "emf"
        bytes = File.binread("spec/fixtures/simple/image1.emf")
        parsed = Emf.parse(bytes)
        puts JSON.generate("backend" => Emf.backend.to_s, "round_trip" => Emf.serialize(parsed) == bytes,
                           "engine" => Emf::Native::Engine.available?, "fiddle" =>
                             $LOADED_FEATURES.any? { |feature| feature.end_with?("fiddle.rb") })
      SCRIPT
      environment = { "EMF_NATIVE" => "0", "EMF_NATIVE_LIBRARY" => ENV.fetch("EMF_TEST_NATIVE_LIBRARY") }
      stdout, stderr, status = Open3.capture3(environment, RbConfig.ruby, "-Ilib", "-e", script)
      expect(status.success?).to be(true), stderr
      expect(JSON.parse(stdout)).to eq("backend" => "native", "round_trip" => true, "engine" => false, "fiddle" => true)
    end

    it "forces the Ruby parser for the whole gem under EMF_PURE_RUBY" do
      skip "the magnus engine is not compiled (rake compile)" unless Emf::Native::Engine.available?

      script = <<~SCRIPT
        require "json"
        require "emf"
        bytes = File.binread("spec/fixtures/simple/image1.emf")
        parsed = Emf.parse(bytes)
        puts JSON.generate("backend" => Emf.backend.to_s, "round_trip" => Emf.serialize(parsed) == bytes)
      SCRIPT
      stdout, stderr, status = Open3.capture3({ "EMF_PURE_RUBY" => "1" }, RbConfig.ruby, "-Ilib", "-e", script)
      expect(status.success?).to be(true), stderr
      expect(JSON.parse(stdout)).to eq("backend" => "ruby", "round_trip" => true)
    end
  end

  describe "the engine surface" do
    let(:engine) { Emf::Native::Engine.resolve }
    let(:bytes) { Emf::SpecSupport::FixturePath.read_fixture("emf", "test-154.emf") }

    before { skip "the magnus engine is not compiled (rake compile)" unless Emf::Native::Engine.available? }

    it "hands Ruby a document id, never a pointer, and owns the document until it is freed" do
      status, document, detail = engine.parse_document(bytes)
      expect([status, detail]).to eq([0, nil])
      expect(document).to be_a(Integer)
      expect(engine.document_kind(document)).to eq(1)
      expect(engine.record_count(document)).to eq(32)
      expect(engine.document_free(document)).to be_nil
      expect { engine.record_count(document) }.to raise_error(ArgumentError, /unknown native document/)
    end

    it "returns each record's original bytes" do
      document = engine.parse_document(bytes)[1]
      record = engine.record_bytes(document, 0)[1]
      expect(record.encoding).to eq(Encoding::ASCII_8BIT)
      expect(record.byteslice(0, 4).unpack1("V")).to eq(17)
      expect(bytes.include?(record)).to be(true)
      expect(engine.record_bytes(document, 9999)).to eq([1, nil, { message: "record index is out of range" }])
    ensure
      engine.document_free(document) if document
    end

    it "encodes the snapshot the hydrators decode" do
      document = engine.parse_document(bytes)[1]
      snapshot = engine.document_snapshot_v3(document)[1]
      expect(snapshot.byteslice(0, 4)).to eq("EMFS")
      expect(snapshot.byteslice(4, 4).unpack1("V")).to eq(3)
      expect(Emf::Native::Snapshot.new(snapshot).record_count).to eq(32)
    ensure
      engine.document_free(document) if document
    end

    it "frames WMF through its own handle kind" do
      wmf = Emf::SpecSupport::FixturePath.read_fixture("wmf", "placeable-line.wmf")
      document = engine.wmf_parse_document(wmf)[1]
      expect(engine.document_kind(document)).to eq(2)
      expect(engine.wmf_snapshot(document)[1].byteslice(0, 4)).to eq("WMFS")
      expect(engine.wmf_rejection(wmf.byteslice(0, 12), 1 << 26, 1 << 20)[1].byteslice(0, 4)).to eq("WMFR")
    ensure
      engine.document_free(document) if document
    end
  end

  describe "model parity with the Ruby parser" do
    before { skip "the magnus engine is not compiled (rake compile)" unless Emf::Native::Engine.available? }

    it "reproduces an EMF metafile" do
      expect(parity(%w[emf test-154.emf]).fetch(:records).size).to eq(32)
    end

    it "reproduces an EMF+ metafile, nested stream included" do
      parsed = parity(%w[simple image1.emf])
      expect(parsed.fetch(:format)).to eq(:emf_plus)
      expect(parsed.fetch(:records).size).to eq(3538)
    end

    it "reproduces an EMF+ metafile with extended records" do
      expect(parity(%w[emf-ea EA-test-file-001.emf]).fetch(:format)).to eq(:emf)
    end

    it "reproduces both WMF shapes" do
      expect(parity(%w[wmf placeable-line.wmf]).fetch(:records).size).to eq(4)
      expect(parity(%w[wmf standard-line.wmf]).fetch(:records).size).to eq(4)
    end
  end
end
