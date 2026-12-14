# frozen_string_literal: true

require "spec_helper"

RSpec.describe "vendored emf crate publishing" do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:manifest) { File.read(File.join(root, "emf-rs/crates/emf/Cargo.toml")) }
  let(:release_config) { File.read(File.join(root, "emf-rs/release-plz.toml")) }

  it "disables Cargo publishing for the emf package" do
    package = manifest.split(/^\[package\]\s*$/).last.split(/^\[/).first
    expect(package).to match(/^name\s*=\s*"emf"\s*$/)
    expect(package).to match(/^publish\s*=\s*false\s*$/)
  end

  it "disables release-plz publishing specifically for emf" do
    packages = release_config.split(/^\[\[package\]\]\s*$/).drop(1)
    package = packages.map { |section| section.split(/^\[/).first }
                      .find { |section| section.match?(/^name\s*=\s*"emf"\s*$/) }
    expect(package).not_to be_nil
    expect(package).to match(/^publish\s*=\s*false\s*$/)
  end
end
