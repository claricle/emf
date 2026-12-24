# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/capability"
require "eikogram/emf/native/emf_plus_stream"
require "eikogram/emf/native/magnus_loader"

# The context architecture: GLOBAL READ-ONLY content is built once, deep-frozen
# and shared with every Ractor; CONTEXT state is per Ractor and never shared.
# A `Ractor.new` block cannot reference the enclosing example, so every class is
# spelled out inside the blocks below.
RSpec.describe "Eikogram::Emf context Ractor safety" do
  # Ruby < 3.4 raises Ractor::UnsafeError when a worker Ractor autoloads a
  # constant ("require by autoload on non-main Ractor is not supported"), so
  # the constants the worker blocks name are loaded in the main Ractor first.
  before(:all) do
    Eikogram::Emf.context
    Eikogram::Emf::Model::Visitor.visit_methods
    Eikogram::Emf::EmfPlus::Records.registry
    Eikogram::Emf::Model::Diagnostic.wmf_type_names
    Eikogram::Emf::Emr::Binary::Records::BitBlt.buffer_specs
    Eikogram::Emf::Native::Engine.available?
    Eikogram::Emf::Capability.default
    Eikogram::Emf::Conformance::Registry.default
  end

  describe "CONTEXT (per Ractor)" do
    it "gives each Ractor its own context" do
      main_context = Eikogram::Emf.context

      expect(main_context).to be(Eikogram::Emf.context)
      expect(ractor_result(Ractor.new { Eikogram::Emf.context.object_id })).not_to eq(main_context.object_id)
    end

    it "memoizes a value once per Ractor" do
      first = ractor_result(Ractor.new { Eikogram::Emf.context.memo(:spec_probe) { [] }.object_id })
      second = ractor_result(Ractor.new { Eikogram::Emf.context.memo(:spec_probe) { [] }.object_id })

      expect(first).not_to eq(second)
      expect(Eikogram::Emf.context.memo(:spec_probe) { [] }).to be_an(Array)
    end

    it "memoizes a false build result too" do
      builds = ractor_result(Ractor.new do
        count = 0
        build = lambda do
          count += 1
          false
        end
        first = Eikogram::Emf.context.memo(:spec_false_probe, &build)
        [first, Eikogram::Emf.context.memo(:spec_false_probe, &build), count]
      end)

      expect(builds).to eq([false, false, 1])
    end

    it "keeps the visit methods of the Ractor that loaded the record classes" do
      # Loading the record classes registers their visit methods in this Ractor only.
      Eikogram::Emf::Model::Emr::Records.name

      expect(Eikogram::Emf::Model::Visitor.visit_methods).to include(:visit_emr_wire_record)
      worker_keys = ractor_result(Ractor.new { Eikogram::Emf::Model::Visitor.visit_methods.keys })
      expect(worker_keys).not_to include(:visit_emr_wire_record)
    end
  end

  describe "GLOBAL READ-ONLY (one shareable object for every Ractor)" do
    it "builds once per Ractor and publishes from the main Ractor" do
      value = Eikogram::Emf.read_only(Eikogram::Emf::Model::Visitor, :SPEC_MAIN_PROBE) { [] }

      expect(Eikogram::Emf::Model::Visitor::SPEC_MAIN_PROBE).to be(value)
      expect(Ractor.shareable?(value)).to be(true)
    end

    it "memoizes a worker's own copy, which cannot publish a constant" do
      ids = ractor_result(Ractor.new do
        first = Eikogram::Emf.read_only(Eikogram::Emf::Model::Visitor, :SPEC_WORKER_PROBE) { [] }
        [first.object_id, Eikogram::Emf.read_only(Eikogram::Emf::Model::Visitor, :SPEC_WORKER_PROBE) { [] }.object_id]
      end)

      expect(ids.first).to eq(ids.last)
      expect(Eikogram::Emf::Model::Visitor.const_defined?(:SPEC_WORKER_PROBE, false)).to be(false)
    end

    it "publishes the capability ledger" do
      ledger = Eikogram::Emf::Capability.default

      expect(Ractor.shareable?(ledger)).to be(true)
      expect(Eikogram::Emf::Capability::DEFAULT).to be(ledger)
      expect(ractor_result(Ractor.new { Eikogram::Emf::Capability.default.object_id })).to eq(ledger.object_id)
    end

    it "publishes the EMF+ record registry" do
      registry = Eikogram::Emf::EmfPlus::Records.registry

      expect(Ractor.shareable?(registry)).to be(true)
      expect(ractor_result(Ractor.new { Eikogram::Emf::EmfPlus::Records.registry.object_id })).to eq(registry.object_id)
    end

    it "publishes the WMF record type names" do
      names = Eikogram::Emf::Model::Diagnostic.wmf_type_names

      expect(Ractor.shareable?(names)).to be(true)
      expect(ractor_result(Ractor.new { Eikogram::Emf::Model::Diagnostic.wmf_type_names[0x0B] })).to eq("META_SETWINDOWORG")
    end

    it "publishes the declared variable buffers of a record class" do
      specs = Eikogram::Emf::Emr::Binary::Records::BitBlt.buffer_specs

      expect(Ractor.shareable?(specs)).to be(true)
      expect(ractor_result(Ractor.new { Eikogram::Emf::Emr::Binary::Records::BitBlt.buffer_specs.keys })).to eq(specs.keys)
    end

    it "answers the native engine probe identically in every Ractor" do
      probe = Eikogram::Emf::Native::Engine.available?

      expect(ractor_result(Ractor.new { Eikogram::Emf::Native::Engine.available? })).to eq(probe)
    end
  end

  describe "class-level state" do
    it "keeps the per-Ractor registries off class instance variables" do
      expect(Eikogram::Emf::Emr::Binary::ValueView.instance_variables).to be_empty
      expect(Eikogram::Emf::Model::Visitor.instance_variables).to be_empty
      expect(Eikogram::Emf::Conformance::Registry.instance_variables).to be_empty
      expect(Eikogram::Emf::Model::Diagnostic.instance_variables).to be_empty
      expect(Eikogram::Emf::Capability.instance_variables).to be_empty
      expect(Eikogram::Emf::Emr::Binary::WireCopy.instance_variables).to be_empty
      color = Eikogram::Emf::Model::Geometry::Color
      expect(color.const_get(:WireTemplate, false).instance_variables).to be_empty
    end

    it "keeps the growing registries and the locks out of constants" do
      Eikogram::Emf::Conformance::Registry.default

      stateful = lambda do |mod|
        mod.constants(false).count do |name|
          value = mod.const_get(name, false)
          value.is_a?(Mutex) || value.is_a?(Monitor) || value.is_a?(ObjectSpace::WeakMap) ||
            (value.is_a?(Hash) && !value.frozen?)
        end
      end

      expect(stateful.call(Eikogram::Emf::Emr::Binary::WireCopy)).to be_zero
      expect(stateful.call(Eikogram::Emf::Native::EmfPlusStream)).to be_zero
      expect(stateful.call(Eikogram::Emf::Conformance::Registry)).to be_zero
      expect(stateful.call(Eikogram::Emf::Conformance::BitmapRules)).to be_zero
      expect(stateful.call(Eikogram::Emf::Conformance::TextRules)).to be_zero
      expect(stateful.call(Eikogram::Emf::Conformance::CommentEscapeRules)).to be_zero
    end
  end

  # The extension declares itself Ractor-safe (rb_ext_ractor_safe), so a worker
  # Ractor reaches the framing core directly instead of answering "unsafe
  # method". Its one piece of process-wide state is the document registry, and
  # every access to it runs under the registry lock, so workers serialize on it
  # exactly as threads do. `Engine.available?` alone does not prove any of this:
  # its result is published from the main Ractor, so the worker never calls the
  # extension on that path.
  describe "the native engine in a worker Ractor" do
    before do
      skip "the magnus engine is not compiled (rake compile)" unless Eikogram::Emf::Native::Engine.available?
    end

    let(:emf_bytes) { Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf") }
    let(:wmf_bytes) { Eikogram::Emf::SpecSupport::FixturePath.read_fixture("wmf", "placeable-line.wmf") }

    it "parses an EMF document, reads it back and releases it" do
      parsed = ractor_result(Ractor.new(emf_bytes) do |bytes|
        engine = Eikogram::Emf::Native::Engine.resolve
        status, document, = engine.parse_document(bytes)
        snapshot_status, snapshot, = engine.document_snapshot_v3(document)
        read = [status, engine.document_kind(document), engine.record_count(document),
                snapshot_status, snapshot.bytesize]
        engine.document_free(document)
        read
      end)

      expect(parsed.first(4)).to eq([0, 1, 3538, 0])
      expect(parsed.last).to be_positive
    end

    it "parses a WMF document in a worker Ractor" do
      parsed = ractor_result(Ractor.new(wmf_bytes) do |bytes|
        engine = Eikogram::Emf::Native::Engine.resolve
        status, document, = engine.wmf_parse_document(bytes)
        snapshot_status, snapshot, = engine.wmf_snapshot(document)
        read = [status, engine.document_kind(document), snapshot_status, snapshot.bytesize]
        engine.document_free(document)
        read
      end)

      expect(parsed.first(3)).to eq([0, 2, 0])
      expect(parsed.last).to be_positive
    end

    it "answers an unknown document id instead of reaching freed memory" do
      unknown = ractor_result(Ractor.new do
        engine = Eikogram::Emf::Native::Engine.resolve
        engine.document_free(0)
        begin
          engine.record_count(0)
          nil
        rescue ArgumentError => e
          e.message
        end
      end)

      expect(unknown).to eq("unknown native document id 0")
    end

    it "runs the magnus loader lane in a worker Ractor" do
      read = ractor_result(Ractor.new(emf_bytes) do |bytes|
        loader = Eikogram::Emf::Native::MagnusLoader.new(Eikogram::Emf::Native::Engine.resolve)
        loader.document(bytes) do |document|
          [loader.snapshot(document).bytesize, loader.record_bytes(document, 0).bytesize]
        end
      end)

      expect(read.first).to be_positive
      expect(read.last).to be_positive
    end

    it "serializes concurrent workers on the one document registry" do
      workers = Array.new(4) do
        Ractor.new(emf_bytes) do |bytes|
          engine = Eikogram::Emf::Native::Engine.resolve
          status, document, = engine.parse_document(bytes)
          _, snapshot, = engine.document_snapshot_v3(document)
          engine.document_free(document)
          [status, snapshot.bytesize]
        end
      end
      snapshots = workers.map { |worker| ractor_result(worker) }

      expect(snapshots.map(&:first)).to all(eq(0))
      expect(snapshots.map(&:last).uniq.size).to eq(1)
    end
  end

  # The parse path (issue #183). A worker Ractor parses on the magnus lane:
  # framing, the header, diagnostics and the record bytes are plain Ruby over the
  # snapshot, and the tables they read are GLOBAL READ-ONLY (shareable). What a
  # worker cannot do is build a BinData wire or reach Fiddle — bindata memoises
  # class-level state, reads a class variable on every instantiation and mutates
  # its class-level DSL parser on the way, and Fiddle's dlopen is Ractor-unsafe —
  # so the pure-Ruby backend, the record ABI lane, the Fiddle lane, EMF
  # serialization (whose header is written from a wire), a record's wire and its
  # field values answer Eikogram::Emf::MainRactorRequiredError there instead of
  # an error out of bindata's or Fiddle's internals.
  describe "the parse path in a worker Ractor" do
    let(:emf_bytes) { Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf") }
    let(:font_bytes) { Eikogram::Emf::SpecSupport::FixturePath.read_fixture("emf-color-text", "font-face-weight.emf") }
    let(:wmf_bytes) { Eikogram::Emf::SpecSupport::FixturePath.read_fixture("wmf", "placeable-line.wmf") }

    # A worker Ractor on Ruby < 3.4 cannot load a file, and the lane's files load
    # lazily, so the main Ractor parses and serializes each fixture first: that
    # is the whole recipe for those versions (on 3.4+ a cold worker loads them
    # itself).
    before(:all) do
      Eikogram::Emf::MainRactorRequiredError.name
      next unless Eikogram::Emf::Native::Engine.available?

      %w[simple/image1.emf emf-color-text/font-face-weight.emf wmf/placeable-line.wmf].each do |path|
        metafile = Eikogram::Emf.parse(Eikogram::Emf::SpecSupport::FixturePath.read_fixture(*path.split("/")))
        Eikogram::Emf.serialize(metafile)
      end
    end

    # The magnus extension is the one lane a worker can parse on: the Fiddle lane
    # dlopen()s its library, and Fiddle is not Ractor-safe.
    def skip_unless_worker_lane!
      return if Eikogram::Emf::Native::Engine.available?

      skip "the magnus engine is not compiled (rake compile), and no other lane parses in a worker Ractor"
    end

    it "parses an EMF document, framing the records the main Ractor frames" do
      skip_unless_worker_lane!

      worker = ractor_result(Ractor.new(emf_bytes) do |bytes|
        metafile = Eikogram::Emf.parse(bytes)
        [metafile.format, metafile.errors.size, metafile.records.map(&:type_id), metafile.records.map(&:to_binary_s)]
      end)
      metafile = Eikogram::Emf.parse(emf_bytes)

      expect(worker.first(2)).to eq([metafile.format, 0])
      expect(worker[2]).to eq(metafile.records.map(&:type_id))
      expect(worker.last).to eq(metafile.records.map(&:to_binary_s))
    end

    it "answers the format and parses a file from a path" do
      skip_unless_worker_lane!

      path = Eikogram::Emf::SpecSupport::FixturePath.fixture("wmf", "placeable-line.wmf")
      answered = ractor_result(Ractor.new(path) do |file|
        [Eikogram::Emf.detect_format(File.binread(file)), Eikogram::Emf.parse_file(file).records.size]
      end)

      expect(answered).to eq([:wmf, 4])
    end

    it "parses and serializes a WMF document" do
      skip_unless_worker_lane!

      round_trip = ractor_result(Ractor.new(wmf_bytes) do |bytes|
        metafile = Eikogram::Emf.parse(bytes)
        [metafile.format, metafile.records.size, Eikogram::Emf.serialize(metafile) == bytes]
      end)

      expect(round_trip).to eq([:wmf, 4, true])
    end

    # Snapshot family 90 (EMR_CREATEFONTINDIRECTW) is the one family whose wire
    # the native lane used to build at parse time: a BinData font inside a
    # BinData record. It answers its decoded fields as a FontWire now, so a
    # document with fonts frames in a worker like any other.
    it "frames the font records without building their wires" do
      skip_unless_worker_lane!

      fonts = ractor_result(Ractor.new(font_bytes) do |bytes|
        metafile = Eikogram::Emf.parse(bytes)
        metafile.records.select { |record| record.type_id == 82 }.map do |record|
          [record.wire_class.name, record.to_binary_s.bytesize]
        end
      end)
      main = Eikogram::Emf.parse(font_bytes).records.select { |record| record.type_id == 82 }

      expect(fonts.size).to eq(8)
      expect(fonts.map(&:first).uniq).to eq(["Eikogram::Emf::Emr::Binary::Records::CreateFontIndirectW"])
      expect(fonts.map(&:last)).to eq(main.map { |record| record.to_binary_s.bytesize })
    end

    it "refuses the pure-Ruby parser instead of raising out of bindata" do
      previous = ENV.fetch("EMF_BACKEND", nil)
      ENV["EMF_BACKEND"] = "ruby"
      refused = ractor_result(Ractor.new(emf_bytes) do |bytes|
        Eikogram::Emf.parse(bytes)
        nil
      rescue Eikogram::Emf::MainRactorRequiredError => e
        [e.class.name, e.message]
      end)

      expect(refused.first).to eq("Eikogram::Emf::MainRactorRequiredError")
      expect(refused.last).to include("the pure-Ruby parser runs only in the Ractor that loaded the gem")
    ensure
      previous ? ENV["EMF_BACKEND"] = previous : ENV.delete("EMF_BACKEND")
    end

    # EMF_NATIVE=0 switches the magnus lane off, so the Fiddle lane answers —
    # installed or not, its answer in a worker is the same clear error, because
    # Fiddle's dlopen and every call through the handle are Ractor-unsafe.
    it "refuses the Fiddle lane instead of raising Ractor::UnsafeError" do
      previous_backend = ENV.fetch("EMF_BACKEND", nil)
      previous_native = ENV.fetch("EMF_NATIVE", nil)
      ENV["EMF_BACKEND"] = "native"
      ENV["EMF_NATIVE"] = "0"
      refused = ractor_result(Ractor.new(emf_bytes) do |bytes|
        Eikogram::Emf.parse(bytes)
        nil
      rescue Eikogram::Emf::MainRactorRequiredError => e
        [e.class.name, e.message]
      end)

      expect(refused.first).to eq("Eikogram::Emf::MainRactorRequiredError")
      expect(refused.last).to include("the Fiddle lane runs only in the Ractor that loaded the gem")
    ensure
      previous_backend ? ENV["EMF_BACKEND"] = previous_backend : ENV.delete("EMF_BACKEND")
      previous_native ? ENV["EMF_NATIVE"] = previous_native : ENV.delete("EMF_NATIVE")
    end

    it "refuses a record's wire and its field values" do
      skip_unless_worker_lane!

      answers = ractor_result(Ractor.new(emf_bytes) do |bytes|
        record = Eikogram::Emf.parse(bytes).records.first
        %i[wire values].map do |ask|
          record.public_send(ask)
          nil
        rescue Eikogram::Emf::MainRactorRequiredError => e
          e.class.name
        end
      end)

      expect(answers).to eq(%w[Eikogram::Emf::MainRactorRequiredError Eikogram::Emf::MainRactorRequiredError])
    end

    it "refuses EMF serialization, whose header is written from a wire" do
      skip_unless_worker_lane!

      answer = ractor_result(Ractor.new(emf_bytes) do |bytes|
        metafile = Eikogram::Emf.parse(bytes)
        begin
          Eikogram::Emf.serialize(metafile)
          nil
        rescue Eikogram::Emf::MainRactorRequiredError => e
          e.class.name
        end
      end)

      expect(answer).to eq("Eikogram::Emf::MainRactorRequiredError")
    end
  end
end
