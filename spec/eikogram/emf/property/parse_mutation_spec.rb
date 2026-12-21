# frozen_string_literal: true

require "spec_helper"
require "json"
require "tempfile"
require_relative "../../../support/byte_mutator"
require_relative "../conformance/support/fuzz_capped"

RSpec.describe "Parsing seeded hostile metafiles" do
  iterations = Integer(ENV.fetch("EMF_FUZZ_ITERATIONS", "8"), 10)
  raise ArgumentError, "EMF_FUZZ_ITERATIONS must be positive" unless iterations.positive?

  seed_base = Integer(ENV.fetch("EMF_FUZZ_SEED", "20261028"), 10)

  root = File.expand_path("../../../fixtures", __dir__)
  families = { "emf" => "emf/*.emf", "emf-ea" => "emf-ea/*.emf",
               "wmf" => "wmf/*.wmf", "simple EMF+" => "simple/*.emf" }

  def parse_mutation(bytes, result_path)
    Eikogram::Emf.parse(bytes)
  rescue Eikogram::Emf::Error
    File.write(result_path, JSON.generate("result" => "rejected"))
    raise
  rescue StandardError => e
    File.write(result_path, JSON.generate(exception_observation(e)))
    raise
  end

  def observe_round_trip(model)
    serialized = Eikogram::Emf.serialize(model)
    repeated = Eikogram::Emf.serialize(Eikogram::Emf.parse(serialized))
    { "result" => serialized == repeated ? "stable" : "unstable" }
  rescue StandardError => e
    exception_observation(e)
  end

  def exception_observation(error)
    { "result" => "exception", "class" => error.class.name, "message" => error.message,
      "location" => error.backtrace.first }
  end

  def capped_observation(bytes)
    Tempfile.create("emf-mutation") do |file|
      outcome = Eikogram::Emf::SpecSupport::FuzzCapped.run do
        model = parse_mutation(bytes, file.path)
        File.write(file.path, JSON.generate(observe_round_trip(model)))
      end
      observation = file.size.positive? ? JSON.parse(File.read(file.path)) : {}
      [outcome, observation]
    end
  end

  families.each do |family, glob|
    fixtures = Dir[File.join(root, glob)]
    raise "No fixtures for #{family}" if fixtures.empty?

    iterations.times do |index|
      seed = seed_base + index
      operation = Eikogram::Emf::SpecSupport::ByteMutator::OPERATIONS[index % 4]
      fixture = fixtures[index % fixtures.length]

      it "accepts or rejects #{family}/#{File.basename(fixture)} #{operation} seed=#{seed} with stable serialization" do
        mutator = Eikogram::Emf::SpecSupport::ByteMutator.new(File.binread(fixture), format: family == "wmf" ? :wmf : :emf)
        bytes = mutator.mutate(seed: seed, operation: operation)
        outcome, observation = capped_observation(bytes)
        expect([[:ok, "stable"], [:raised, "rejected"]]).to include([outcome, observation["result"]]),
                                                            "FuzzCapped returned #{outcome}: #{observation.inspect}"
      end
    end
  end
end
