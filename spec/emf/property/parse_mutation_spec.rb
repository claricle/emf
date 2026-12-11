# frozen_string_literal: true

require "spec_helper"
require "json"
require "tempfile"
require_relative "../../support/byte_mutator"
require_relative "../conformance/support/fuzz_capped"

RSpec.describe "Parsing seeded hostile metafiles" do
  iterations = Integer(ENV.fetch("EMF_FUZZ_ITERATIONS", "8"), 10)
  raise ArgumentError, "EMF_FUZZ_ITERATIONS must be positive" unless iterations.positive?

  root = File.expand_path("../../fixtures", __dir__)
  families = { "emf" => "emf/*.emf", "emf-ea" => "emf-ea/*.emf",
               "wmf" => "wmf/*.wmf", "simple EMF+" => "simple/*.emf" }

  def observe_mutation(bytes)
    begin
      model = Emf.parse(bytes)
    rescue Emf::Error
      return { "result" => "rejected" }
    end
    serialized = Emf.serialize(model)
    repeated = Emf.serialize(Emf.parse(serialized))
    { "result" => serialized == repeated ? "stable" : "unstable" }
  rescue StandardError => e
    { "result" => "exception", "class" => e.class.name, "message" => e.message,
      "location" => e.backtrace.first }
  end

  def capped_observation(bytes)
    Tempfile.create("emf-mutation") do |file|
      outcome = Emf::SpecSupport::FuzzCapped.run do
        File.write(file.path, JSON.generate(observe_mutation(bytes)))
      end
      expect(outcome).to eq(:ok), "FuzzCapped returned #{outcome}"
      JSON.parse(File.read(file.path))
    end
  end

  families.each do |family, glob|
    fixtures = Dir[File.join(root, glob)]
    raise "No fixtures for #{family}" if fixtures.empty?

    iterations.times do |index|
      seed = 20_261_028 + index
      operation = Emf::SpecSupport::ByteMutator::OPERATIONS[index % 4]
      fixture = fixtures[index % fixtures.length]

      it "accepts or rejects #{family}/#{File.basename(fixture)} #{operation} seed=#{seed} with stable serialization" do
        mutator = Emf::SpecSupport::ByteMutator.new(File.binread(fixture), format: family == "wmf" ? :wmf : :emf)
        bytes = mutator.mutate(seed: seed, operation: operation)
        observation = capped_observation(bytes)
        expect(%w[rejected stable]).to include(observation.fetch("result")), observation.inspect
      end
    end
  end
end
