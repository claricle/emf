# frozen_string_literal: true

require "spec_helper"
require "json"
require "tempfile"
require "eikogram/emf/capability"
require_relative "../../../support/byte_mutator"
require_relative "../conformance/support/fuzz_capped"

RSpec.describe "Canonical serialization and lossiness reports on seeded hostile metafiles" do
  iterations = Integer(ENV.fetch("EMF_FUZZ_ITERATIONS", "8"), 10)
  raise ArgumentError, "EMF_FUZZ_ITERATIONS must be positive" unless iterations.positive?

  seed_base = Integer(ENV.fetch("EMF_FUZZ_SEED", "20261028"), 10)

  root = File.expand_path("../../../fixtures", __dir__)
  families = { "emf" => "emf/*.emf", "emf-ea" => "emf-ea/*.emf",
               "wmf" => "wmf/*.wmf", "simple EMF+" => "simple/*.emf" }

  def exception_observation(error)
    { "result" => "exception", "class" => error.class.name, "message" => error.message,
      "location" => error.backtrace.first }
  end

  # WMF has no canonical mode; its serializer is exercised as-is.
  def serialize_canonical(model)
    if model.format == :wmf
      Eikogram::Emf::Wmf::Serializer.call(model)
    else
      Eikogram::Emf::Emr::Serializer.call(model, canonical: true)
    end
  end

  # An Eikogram::Emf::Error from the hostile input itself (parse, report, first serialize)
  # is a rejection; anything the canonical output does afterwards must succeed.
  def canonical_bytes_of(bytes)
    model = Eikogram::Emf.parse(bytes)
    Eikogram::Emf::Capability::TARGETS.each do |target|
      Eikogram::Emf::Capability::Report.call(model, target: target).to_h
    end
    serialize_canonical(model)
  rescue Eikogram::Emf::Error
    nil
  end

  def observe(bytes)
    canonical = canonical_bytes_of(bytes)
    return { "result" => "rejected" } unless canonical

    again = serialize_canonical(Eikogram::Emf.parse(canonical))
    { "result" => canonical == again ? "stable" : "unstable" }
  rescue StandardError => e
    exception_observation(e)
  end

  def capped_observation(bytes)
    Tempfile.create("emf-canonical-mutation") do |file|
      outcome = Eikogram::Emf::SpecSupport::FuzzCapped.run { File.write(file.path, JSON.generate(observe(bytes))) }
      [outcome, file.size.positive? ? JSON.parse(File.read(file.path)) : {}]
    end
  end

  describe "observation of canonical output" do
    let(:seed_bytes) { File.binread(Dir[File.join(root, "emf/*.emf")].first) }

    # Eikogram::Emf::ParseError takes keywords, not a bare message.
    def parse_error(message)
      Eikogram::Emf::ParseError.new(offset: 0, record_code: nil, message: message)
    end

    it "records a stable result for an unmodified fixture" do
      expect(observe(seed_bytes)).to eq("result" => "stable")
    end

    it "records an exception when the canonical output cannot be parsed again" do
      calls = 0
      allow(Eikogram::Emf).to receive(:parse).and_wrap_original do |original, *args|
        calls += 1
        raise parse_error("canonical output rejected") if calls == 2

        original.call(*args)
      end
      expect(observe(seed_bytes)).to include("result" => "exception", "class" => "Eikogram::Emf::ParseError")
    end

    it "records an exception when the report raises a non-Emf error" do
      allow(Eikogram::Emf::Capability::Report).to receive(:call).and_raise(StandardError, "boom")
      expect(observe(seed_bytes)).to include("result" => "exception", "class" => "StandardError")
    end

    it "records rejected for an Eikogram::Emf::Error on the original input" do
      allow(Eikogram::Emf).to receive(:parse).and_raise(parse_error("bad input"))
      expect(observe(seed_bytes)).to eq("result" => "rejected")
    end

    it "records unstable when canonical output does not re-serialize to the same bytes" do
      outputs = %w[first second].each
      allow(self).to receive(:serialize_canonical) { outputs.next }
      allow(Eikogram::Emf).to receive(:parse).and_call_original
      allow(Eikogram::Emf).to receive(:parse).with("first").and_return(Eikogram::Emf.parse(seed_bytes))
      expect(observe(seed_bytes)).to eq("result" => "unstable")
    end
  end

  families.each do |family, glob|
    fixtures = Dir[File.join(root, glob)]
    raise "No fixtures for #{family}" if fixtures.empty?

    iterations.times do |index|
      seed = seed_base + index
      operation = Eikogram::Emf::SpecSupport::ByteMutator::OPERATIONS[index % 4]
      fixture = fixtures[index % fixtures.length]

      it "reports and canonically serializes #{family}/#{File.basename(fixture)} #{operation} seed=#{seed}" do
        mutator = Eikogram::Emf::SpecSupport::ByteMutator.new(File.binread(fixture),
                                                              format: family == "wmf" ? :wmf : :emf)
        bytes = mutator.mutate(seed: seed, operation: operation)
        outcome, observation = capped_observation(bytes)
        expect([[:ok, "stable"], [:ok, "rejected"]]).to include([outcome, observation["result"]]),
                                                        "FuzzCapped returned #{outcome}: #{observation.inspect}"
      end
    end
  end
end
