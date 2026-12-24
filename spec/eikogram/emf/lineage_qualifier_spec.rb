# frozen_string_literal: true

require "spec_helper"
require "yaml"

RSpec.describe "native lineage qualifiers" do
  let(:root) { File.expand_path("../../..", __dir__) }
  let(:readme) { File.read(File.join(root, "README.adoc")) }
  let(:gemspec) { Gem::Specification.load(File.join(root, "eikogram-emf.gemspec")) }
  let(:manifest) { YAML.safe_load_file(File.join(root, "emf-rs", "LINEAGE.yml")) }
  # The engine repo named in the manifest, so the README cannot drift from it.
  let(:upstream) { manifest.dig("upstream", "repo") }
  # The repo name must end there: eikogram/eikogram-emf is a prefix of this
  # gem's own eikogram/eikogram-emf-ruby.
  let(:upstream_name) { /#{Regexp.escape(upstream)}(?![\w-])/ }
  let(:lineage) do
    readme[/^=== Native lineage$.*?(?=^==)/m] or raise "README has no Native lineage section"
  end

  def row(text, label)
    text[/^\|#{Regexp.escape(label)}\n.*?(?=^\n|^\|===)/m] or raise "no #{label} row"
  end

  it "links emf-rs/LINEAGE.yml as the source of truth" do
    expect(lineage).to include("emf-rs/LINEAGE.yml")
  end

  it "names vendored next to the snapshot ABI binding and the magnus lane" do
    expect(row(lineage, "Snapshot ABI binding")).to match(/vendored/i)
    expect(row(lineage, "Magnus lane (`ext/emf_native`)")).to match(/vendored/i)
  end

  it "names the manifest's upstream repo next to the record ABI binding" do
    expect(row(lineage, "Record ABI binding")).to match(upstream_name)
  end

  it "qualifies the intro and Status native claims" do
    expect(readme.lines.first(8).join).to match(/vendored.*Native lineage/m)
    status = readme[/^\* \*\*Native backend\*\*.*?(?=^\* \*\*Qualification)/m]
    expect(status).to include("<<Native lineage>>").and match(/vendored/)
  end

  # A blanket "vendored, not the upstream engine" qualifier is wrong: the record
  # ABI binding is built from the upstream repo at the LINEAGE.yml pin.
  shared_examples "a scoped lineage qualifier" do
    # The path and its tree must sit in the same clause, in either order.
    def same_clause(path, tree)
      path = Regexp.escape(path)
      /#{path}[^.;)]*#{tree}|#{tree}[^.;),]*#{path}/i
    end

    it "credits the record ABI binding to the manifest's upstream repo" do
      expect(text).to match(same_clause("record ABI binding", upstream_name))
    end

    it "names vendored emf-rs/ only for the snapshot ABI binding and the magnus lane" do
      expect(text).to match(same_clause("snapshot ABI binding and the magnus lane", "vendored"))
    end

    it "does not deny the upstream repo for the whole native backend" do
      expect(text).not_to match(/not the #{upstream_name} engine/)
    end
  end

  describe "the README intro" do
    let(:text) { readme.split("\n\n")[1].tr("\n", " ") }

    it_behaves_like "a scoped lineage qualifier"
  end

  describe "the gemspec description" do
    let(:text) { gemspec.description }

    it_behaves_like "a scoped lineage qualifier"
  end

  it "does not repeat the 40-hex pin in the README" do
    pin = manifest.dig("upstream", "record_abi_revision")
    expect(readme).not_to include(pin)
    expect(readme).not_to match(/\b\h{40}\b/)
  end

  it "does not describe the gem as an unqualified optional native backend" do
    [gemspec.summary, gemspec.description].each do |text|
      expect(text).to include("vendored emf-rs lineage")
      expect(text).not_to match(/optional native backend(?! \()/)
    end
  end
end
