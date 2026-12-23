# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/capability"
require "eikogram/emf/native/emf_plus_stream"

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
end
