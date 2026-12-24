# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "spec_helper"

# emf-rs/fuzz/seeds.py validates seeds.json against spec/fixtures/manifest.json before the
# native-fuzz workflow materializes a corpus. These examples hold the same contract from the
# Ruby suite, so a fixture added to the manifest without a seed fails here as well as in CI.
RSpec.describe "Fuzz seed manifest" do
  root = File.expand_path("../..", __dir__)
  seeds = JSON.parse(File.read(File.join(root, "emf-rs/fuzz/seeds.json"))).fetch("seeds")
  fixtures = JSON.parse(File.read(File.join(root, "spec/fixtures/manifest.json"))).fetch("fixtures")

  # The kind seeds.py requires for a manifest fixture.
  expected_kind = lambda do |row|
    path = row.fetch("path")
    if path.include?("/wmf/") then "wmf"
    elsif path.include?("/emf-corrupted/") then "original-corrupt"
    elsif row["provenance"] == "synthetic" then "synthetic"
    else "original-valid"
    end
  end

  it "registers every manifest fixture as a seed with its identity and kind" do
    by_path = seeds.to_h { |seed| [seed.fetch("path"), seed] }

    expect(fixtures.map { |row| row.fetch("path") } - by_path.keys).to eq([])
    fixtures.each do |row|
      seed = by_path.fetch(row.fetch("path"))
      expect(seed).to include(
        "sha256" => row.fetch("sha256"), "size_bytes" => row.fetch("size_bytes"), "kind" => expected_kind.call(row)
      )
      expect(seed.fetch("targets")).to match_array(%w[parse serialize ffi])
    end
  end

  it "keeps the original corpus counts seeds.py pins" do
    counts = seeds.map { |seed| seed.fetch("kind") }.tally
    expect(counts.values_at("original-valid", "original-corrupt")).to eq([208, 21])
  end

  it "matches each seed's bytes on disk" do
    seeds.each do |seed|
      bytes = File.binread(File.join(root, seed.fetch("path")))
      identity = [Digest::SHA256.hexdigest(bytes), bytes.bytesize]
      expect(identity).to eq(seed.values_at("sha256", "size_bytes")), seed.fetch("path")
    end
  end
end
