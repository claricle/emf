# frozen_string_literal: true

require "spec_helper"
require "yaml"

RSpec.describe "native lineage qualifiers" do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:readme) { File.read(File.join(root, "README.adoc")) }
  let(:gemspec) { Gem::Specification.load(File.join(root, "emf.gemspec")) }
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

  it "names claricle/emf-rs next to the record ABI binding" do
    expect(row(lineage, "Record ABI binding")).to include("claricle/emf-rs")
  end

  it "qualifies the intro and Status native claims" do
    expect(readme.lines.first(8).join).to match(/vendored.*Native lineage/m)
    status = readme[/^\* \*\*Native backend\*\*.*?(?=^\* \*\*Qualification)/m]
    expect(status).to include("<<Native lineage>>").and match(/vendored/)
  end

  it "does not repeat the 40-hex pin in the README" do
    pin = YAML.safe_load_file(File.join(root, "emf-rs", "LINEAGE.yml")).dig("upstream", "record_abi_revision")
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
