# frozen_string_literal: true

require "spec_helper"
require "json"
require "tempfile"
require "emf/capability"
require_relative "../../support/byte_mutator"
require_relative "../conformance/support/fuzz_capped"

RSpec.describe "Canonical serialization and lossiness reports on seeded hostile metafiles" do
  iterations = Integer(ENV.fetch("EMF_FUZZ_ITERATIONS", "8"), 10)
  raise ArgumentError, "EMF_FUZZ_ITERATIONS must be positive" unless iterations.positive?

  seed_base = Integer(ENV.fetch("EMF_FUZZ_SEED", "20261028"), 10)

  root = File.expand_path("../../fixtures", __dir__)
  families = { "emf" => "emf/*.emf", "emf-ea" => "emf-ea/*.emf",
               "wmf" => "wmf/*.wmf", "simple EMF+" => "simple/*.emf" }

  def exception_observation(error)
    { "result" => "exception", "class" => error.class.name, "message" => error.message,
      "location" => error.backtrace.first }
  end

  # WMF has no canonical mode; its serializer is exercised as-is.
  def serialize_canonical(model)
    model.format == :wmf ? Emf::Wmf::Serializer.call(model) : Emf::Emr::Serializer.call(model, canonical: true)
  end

  def observe(bytes)
    begin
      model = Emf.parse(bytes)
    rescue Emf::Error
      return { "result" => "rejected" }
    end
    Emf::Capability::TARGETS.each { |target| Emf::Capability::Report.call(model, target: target).to_h }
    canonical = serialize_canonical(model)
    again = serialize_canonical(Emf.parse(canonical))
    { "result" => canonical == again ? "stable" : "unstable" }
  rescue Emf::Error
    { "result" => "rejected" }
  rescue StandardError => e
    exception_observation(e)
  end

  def capped_observation(bytes)
    Tempfile.create("emf-canonical-mutation") do |file|
      outcome = Emf::SpecSupport::FuzzCapped.run { File.write(file.path, JSON.generate(observe(bytes))) }
      [outcome, file.size.positive? ? JSON.parse(File.read(file.path)) : {}]
    end
  end

  families.each do |family, glob|
    fixtures = Dir[File.join(root, glob)]
    raise "No fixtures for #{family}" if fixtures.empty?

    iterations.times do |index|
      seed = seed_base + index
      operation = Emf::SpecSupport::ByteMutator::OPERATIONS[index % 4]
      fixture = fixtures[index % fixtures.length]

      it "reports and canonically serializes #{family}/#{File.basename(fixture)} #{operation} seed=#{seed}" do
        mutator = Emf::SpecSupport::ByteMutator.new(File.binread(fixture), format: family == "wmf" ? :wmf : :emf)
        bytes = mutator.mutate(seed: seed, operation: operation)
        outcome, observation = capped_observation(bytes)
        expect([[:ok, "stable"], [:ok, "rejected"]]).to include([outcome, observation["result"]]),
                                                        "FuzzCapped returned #{outcome}: #{observation.inspect}"
      end
    end
  end
end
