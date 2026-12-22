# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Ruby fuzz workflow seed wiring" do
  let(:workflow) { File.read(File.expand_path("../../.github/workflows/ruby-fuzz.yml", __dir__)) }
  let(:run_script) { workflow[/run: \|\n(.*)\z/m, 1] }

  it "exports the generated seed as EMF_FUZZ_SEED before running rspec" do
    export = run_script.index('export EMF_FUZZ_SEED="$seed"')
    rspec = run_script.index("bundle exec rspec spec/eikogram/emf/property --seed")

    expect(export).not_to be_nil
    expect(export).to be < rspec
  end

  it "includes EMF_FUZZ_SEED in the replay command" do
    replay = run_script.lines.find { |line| line.include?("rerun:") }

    expect(replay).to include("EMF_FUZZ_SEED=$seed")
    expect(replay).to include("EMF_FUZZ_ITERATIONS=$EMF_FUZZ_ITERATIONS")
  end
end
