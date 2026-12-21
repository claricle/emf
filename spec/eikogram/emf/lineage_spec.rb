# frozen_string_literal: true

require "spec_helper"
require "yaml"

RSpec.describe "emf-rs lineage manifest" do
  let(:root) { File.expand_path("../../..", __dir__) }
  let(:manifest_path) { File.join(root, "emf-rs", "LINEAGE.yml") }
  let(:manifest) { YAML.safe_load_file(manifest_path) }
  let(:cargo) { File.read(File.join(root, "emf-rs", "Cargo.toml")) }
  let(:members) do
    cargo[/^\[workspace\].*?^members\s*=\s*\[(.*?)\]/m, 1].scan(%r{"crates/([^"]+)"}).flatten
  end

  it "exists and parses" do
    expect(File).to exist(manifest_path)
    expect(manifest).to be_a(Hash)
    expect(manifest.dig("upstream", "repo")).to eq("eikogram/eikogram-emf-rs")
    expect(manifest["sync_direction"]).to be_a(String).and(satisfy { |s| !s.empty? })
  end

  it "classifies every workspace member and nothing else" do
    expect(members).not_to be_empty
    classified = manifest["crates"].keys
    expect(members - classified).to eq([])
    expect(classified - members).to eq([])
    manifest["crates"].each_value do |crate|
      expect(%w[vendored-only mirrored]).to include(crate["origin"])
      expect(crate["abi"]).to be_a(String)
    end
  end

  it "takes the record-abi pin from the manifest, not from a literal in rust.yml" do
    workflow = File.read(File.join(root, ".github", "workflows", "rust.yml"))
    expect(manifest.dig("upstream", "record_abi_revision")).to match(/\A[0-9a-f]{40}\z/)
    expect(workflow).not_to match(/\b[0-9a-f]{40}\b/)
    expect(workflow).to include("emf-rs/LINEAGE.yml", "record_abi_revision")
    expect(workflow).to match(/echo "EMF_RS_REVISION=.*" >> "\$GITHUB_ENV"/)
    expect(workflow).to include("ref: ${{ env.EMF_RS_REVISION }}")
  end

  it "matches the vendored eikogram-emf-ffi header exports" do
    header = File.read(File.join(root, "emf-rs", "crates", "eikogram-emf-ffi", "include", "emf.h"))
    ffi = manifest.dig("crates", "eikogram-emf-ffi")
    ffi["exports"].each { |sym| expect(header).to match(/\b#{sym}\s*\(/) }
    ffi["not_exported"].each { |sym| expect(header).not_to match(/\b#{sym}\b/) }
  end

  describe "README.adoc" do
    let(:readme) { File.read(File.join(root, "README.adoc")) }

    it "mentions emf-rs/LINEAGE.yml" do
      expect(readme).to include("emf-rs/LINEAGE.yml")
    end

    it "gives every paragraph naming a native ABI one of the two lineage labels" do
      labels = ["vendored `emf-rs/`", "eikogram/eikogram-emf-rs"]
      paragraphs = readme.split(/\n\s*\n/).grep(/\b(snapshot|record) ABI\b/i)
      expect(paragraphs).not_to be_empty
      expect(paragraphs.reject { |para| labels.any? { |l| para.include?(l) } }).to eq([])
    end
  end
end
