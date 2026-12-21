# frozen_string_literal: true

require "spec_helper"
require "yaml"

RSpec.describe "Native lineage documentation" do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:document) { File.read(File.join(root, "docs/native-lineage.adoc")) }

  it "records the upstream revision used by the record ABI job" do
    workflow = YAML.load_file(File.join(root, ".github/workflows/rust.yml"))
    revision = workflow.fetch("jobs").fetch("record-abi").fetch("env").fetch("EMF_RS_REVISION")
    expect(revision).to match(/\A[0-9a-f]{40}\z/)
    expect(document[/^:emf-rs-revision: (\S+)$/, 1]).to eq(revision)
  end

  it "lists every crate in the gem's Rust workspace" do
    manifest = File.read(File.join(root, "emf-rs/Cargo.toml"))
    workspace = manifest.split("[workspace]", 2).fetch(1).split(/^\[/, 2).first
    members = workspace.match(/members\s*=\s*\[([^\]]+)\]/m)[1].scan(/"([^"]+)"/).flatten
    expect(members).not_to be_empty
    members.each { |member| expect(document).to include("`emf-rs/#{member}`") }
  end

  it "is linked from the gem README" do
    readme = File.read(File.join(root, "README.adoc"))
    expect(readme).to match(%r{link:docs/native-lineage\.adoc\[[^\]]+\]})
  end
end
