# frozen_string_literal: true

require "spec_helper"
require "digest"
require "json"
require "open3"
require "rbconfig"
require "eikogram/emf/native/emf_plus_source"
require "eikogram/emf/native/emf_plus_stream"
require "eikogram/emf/native/magnus_loader"
require "eikogram/emf/native/snapshot"
require_relative "../../../support/native_library_context"
require_relative "../../../support/emf_plus_native_stream_support"

# The in-gem lane: Eikogram::Emf::NativeEngine (ext/emf_native) behind the same Adapter and
# hydrators the Fiddle lane uses. Every example skips when the extension is not
# compiled (a source checkout without cargo), and the engine reports its own ABI
# so a stale extension answers "absent" instead of half-working.
RSpec.describe "Eikogram::Emf magnus lane" do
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
      wire = record.wire.class.name if record.is_a?(Eikogram::Emf::Model::Emr::Records::WireAdapter)
      [record.type_id.to_i, record.offset, record.class.name, wire]
    end
    { format: metafile.format, records: records,
      errors: metafile.errors.map { |error| [error.class.name, error.message] },
      trailing: metafile.trailing,
      serialized: Digest::SHA256.hexdigest(Eikogram::Emf.serialize(metafile)) }
  end

  def parity(path)
    bytes = Eikogram::Emf::SpecSupport::FixturePath.read_fixture(*path)
    ruby = with_backend("ruby") { summary(Eikogram::Emf.parse(bytes)) }
    native = with_backend("native") { summary(Eikogram::Emf.parse(bytes)) }
    expect(native).to eq(ruby)
    expect(native.fetch(:serialized)).to eq(Digest::SHA256.hexdigest(bytes))
    native
  end

  describe "Eikogram::Emf::Native::Engine" do
    it "answers the ABI version its loader was written against, and only when compiled" do
      skip "the magnus engine is not compiled (rake compile)" unless Eikogram::Emf::Native::Engine.available?

      expect(Eikogram::Emf::Native::Engine.resolve.abi_version).to eq(1)
    end

    it "is preferred over the Fiddle lane, which is never even loaded" do
      skip "the magnus engine is not compiled (rake compile)" unless Eikogram::Emf::Native::Engine.available?

      script = <<~SCRIPT
        require "json"
        require "eikogram/emf"
        bytes = File.binread("spec/fixtures/simple/image1.emf")
        parsed = Eikogram::Emf.parse(bytes)
        puts JSON.generate("backend" => Eikogram::Emf.backend.to_s, "round_trip" => Eikogram::Emf.serialize(parsed) == bytes,
                           "engine" => Eikogram::Emf::Native::Engine.available?, "fiddle" =>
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
        require "eikogram/emf"
        bytes = File.binread("spec/fixtures/simple/image1.emf")
        parsed = Eikogram::Emf.parse(bytes)
        puts JSON.generate("backend" => Eikogram::Emf.backend.to_s, "round_trip" => Eikogram::Emf.serialize(parsed) == bytes,
                           "engine" => Eikogram::Emf::Native::Engine.available?, "fiddle" =>
                             $LOADED_FEATURES.any? { |feature| feature.end_with?("fiddle.rb") })
      SCRIPT
      environment = { "EMF_NATIVE" => "0", "EMF_NATIVE_LIBRARY" => ENV.fetch("EMF_TEST_NATIVE_LIBRARY") }
      stdout, stderr, status = Open3.capture3(environment, RbConfig.ruby, "-Ilib", "-e", script)
      expect(status.success?).to be(true), stderr
      expect(JSON.parse(stdout)).to eq("backend" => "native", "round_trip" => true, "engine" => false, "fiddle" => true)
    end

    it "forces the Ruby parser for the whole gem under EMF_PURE_RUBY" do
      skip "the magnus engine is not compiled (rake compile)" unless Eikogram::Emf::Native::Engine.available?

      script = <<~SCRIPT
        require "json"
        require "eikogram/emf"
        bytes = File.binread("spec/fixtures/simple/image1.emf")
        parsed = Eikogram::Emf.parse(bytes)
        puts JSON.generate("backend" => Eikogram::Emf.backend.to_s, "round_trip" => Eikogram::Emf.serialize(parsed) == bytes)
      SCRIPT
      stdout, stderr, status = Open3.capture3({ "EMF_PURE_RUBY" => "1" }, RbConfig.ruby, "-Ilib", "-e", script)
      expect(status.success?).to be(true), stderr
      expect(JSON.parse(stdout)).to eq("backend" => "ruby", "round_trip" => true)
    end
  end

  describe "the engine surface" do
    let(:engine) { Eikogram::Emf::Native::Engine.resolve }
    let(:bytes) { Eikogram::Emf::SpecSupport::FixturePath.read_fixture("emf", "test-154.emf") }

    before { skip "the magnus engine is not compiled (rake compile)" unless Eikogram::Emf::Native::Engine.available? }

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
      status, payload, _detail = engine.record_bytes(document, 9999)
      expect([status, payload]).to eq([1, nil])
    ensure
      engine.document_free(document) if document
    end

    it "reports a failure detail as a typed Detail object with accessors" do
      document = engine.parse_document(bytes)[1]
      _status, _payload, detail = engine.record_bytes(document, 9999)
      expect(detail).to be_a(Eikogram::Emf::NativeEngine::Detail)
      expect(detail.message).to eq("record index is out of range")
      expect(detail.resource).to be_nil
      expect(detail.limit).to be_nil
      expect(detail.actual).to be_nil

      loader = Eikogram::Emf::Native::MagnusLoader.new(engine)
      expect { loader.record_bytes(document, 9999) }
        .to raise_error(Eikogram::Emf::Error, "record index is out of range")
    ensure
      engine.document_free(document) if document
    end

    it "encodes the snapshot the hydrators decode" do
      document = engine.parse_document(bytes)[1]
      snapshot = engine.document_snapshot_v3(document)[1]
      expect(snapshot.byteslice(0, 4)).to eq("EMFS")
      expect(snapshot.byteslice(4, 4).unpack1("V")).to eq(3)
      expect(Eikogram::Emf::Native::Snapshot.new(snapshot).record_count).to eq(32)
    ensure
      engine.document_free(document) if document
    end

    it "frames WMF through its own handle kind" do
      wmf = Eikogram::Emf::SpecSupport::FixturePath.read_fixture("wmf", "placeable-line.wmf")
      document = engine.wmf_parse_document(wmf)[1]
      expect(engine.document_kind(document)).to eq(2)
      expect(engine.wmf_snapshot(document)[1].byteslice(0, 4)).to eq("WMFS")
      expect(engine.wmf_rejection(wmf.byteslice(0, 12), 1 << 26, 1 << 20)[1].byteslice(0, 4)).to eq("WMFR")
    ensure
      engine.document_free(document) if document
    end

    it "encodes the nested EMF+ snapshot (EPSN) the stream reads" do
      plus = Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf")
      document = engine.parse_document(plus)[1]
      snapshot = engine.emf_plus_snapshot(document)[1]
      expect(snapshot.byteslice(0, 4)).to eq("EPSN")
      # Version 2: per-comment recovering framing and the typed SetTSClip family,
      # which is what lib/eikogram/emf/native/emf_plus_loader.rb asks the Fiddle lane for.
      expect(snapshot.byteslice(4, 4).unpack1("V")).to eq(2)
      expect(Eikogram::Emf::Native::EmfPlusSnapshot.new(snapshot).segments.size).to eq(214)
    ensure
      engine.document_free(document) if document
    end

    it "refuses the nested EMF+ snapshot for a WMF document" do
      wmf = Eikogram::Emf::SpecSupport::FixturePath.read_fixture("wmf", "placeable-line.wmf")
      document = engine.wmf_parse_document(wmf)[1]
      expect { engine.emf_plus_snapshot(document) }.to raise_error(ArgumentError, /not an EMF document/)
    ensure
      engine.document_free(document) if document
    end
  end

  describe "model parity with the Ruby parser" do
    before { skip "the magnus engine is not compiled (rake compile)" unless Eikogram::Emf::Native::Engine.available? }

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

  # The last non-accelerated path: the nested EMF+ stream (EmfPlusStream), which
  # the lane used to hand back to the Ruby framer because it only knew how to ask
  # a platform library for its snapshot.
  describe "EMF+ nested stream parity with the Ruby framer" do
    let(:support) { Eikogram::Emf::SpecSupport::EmfPlusNativeStreamSupport }
    # Every EMF+-bearing fixture in the corpus, the corrupted files included.
    let(:emf_plus) do
      support.fixture_paths.to_h { |path| [path, support.try_parse(File.binread(path))] }
             .select { |_path, metafile| metafile&.format == :emf_plus }
    end

    before { skip "the magnus engine is not compiled (rake compile)" unless Eikogram::Emf::Native::Engine.available? }

    def native_stream(bytes)
      with_backend("native") { Eikogram::Emf.parse(bytes).emf_plus_stream }
    end

    it "finds the EMF+-bearing fixtures" do
      expect(emf_plus.size).to eq(27)
      expect(emf_plus.keys).to include("spec/fixtures/simple/image1.emf")
    end

    it "frames every EMF+ fixture natively, with no fallback to the Ruby framer" do
      fallback = emf_plus.keys.reject { |path| native_stream(File.binread(path)).is_a?(Eikogram::Emf::Native::EmfPlusStream) }
      expect(fallback).to eq([])
    end

    it "builds the same segments, records, gaps, errors and object diagnostics as Ruby" do
      emf_plus.each do |path, metafile|
        native = native_stream(File.binread(path))
        expect(support.view(native)).to eq(support.view(metafile.emf_plus_stream)), path
        expect(native.objects.errors.map(&:message)).to eq(metafile.emf_plus_stream.objects.errors.map(&:message)), path
        expect(support.native_diagnostics(native)).to eq(support.ruby_diagnostics(native)), path
      end
    end

    it "round-trips the source bytes exactly, unedited and through an identity edit" do
      emf_plus.each_key do |path|
        bytes = File.binread(path)
        native = native_stream(bytes)
        expect(Eikogram::Emf::Emr::Serializer.call(native.to_metafile)).to eq(bytes), path
        first = native.records.first
        expect(Eikogram::Emf::Emr::Serializer.call(native.edit { |editor| editor.replace(first, first.record) })).to eq(bytes), path
      end
    end

    it "asks the framing core for the same snapshot bytes the Fiddle lane reads" do
      skip "set EMF_TEST_NATIVE_LIBRARY to run native specs" unless ENV.key?("EMF_TEST_NATIVE_LIBRARY")
      fiddle = Eikogram::Emf::Native::EmfPlusLoader.new(ENV.fetch("EMF_TEST_NATIVE_LIBRARY"))
      magnus = Eikogram::Emf::Native::MagnusLoader.new(Eikogram::Emf::Native::Engine.resolve)
      emf_plus.each_key do |path|
        bytes = File.binread(path)
        expect(magnus.emf_plus_snapshot(bytes)).to eq(fiddle.emf_plus_snapshot(bytes)), path
      end
    end

    it "reports a malformed file as the gem's FormatError, like every other loader call" do
      loader = Eikogram::Emf::Native::MagnusLoader.new(Eikogram::Emf::Native::Engine.resolve)
      expect { loader.emf_plus_snapshot("\0" * 8) }.to raise_error(Eikogram::Emf::FormatError, /unrecognised format/)
    end

    it "keeps the Ruby framer for a Ruby-backed metafile" do
      bytes = Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf")
      expect(with_backend("ruby") { Eikogram::Emf.parse(bytes).emf_plus_stream.class }).to eq(Eikogram::Emf::EmfPlus::Stream)
    end

    it "memoises the stream and rebuilds it through the lane on reload" do
      bytes = Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf")
      metafile = with_backend("native") { Eikogram::Emf.parse(bytes) }
      stream = metafile.emf_plus_stream
      expect(metafile.emf_plus_stream).to equal(stream)
      reloaded = metafile.emf_plus_stream(reload: true)
      expect(reloaded).not_to equal(stream)
      expect(reloaded).to be_a(Eikogram::Emf::Native::EmfPlusStream)
      expect(support.view(reloaded)).to eq(support.view(stream))
    end

    it "hands the stream to whichever lane remains when the engine is switched off" do
      ENV["EMF_NATIVE"] = "0"
      expect(Eikogram::Emf::Native::EmfPlusSource.magnus_loader).to be_nil
    ensure
      ENV.delete("EMF_NATIVE")
    end
  end
end
