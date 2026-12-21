# frozen_string_literal: true

require "spec_helper"

RSpec.describe "CHANGELOG.adoc" do
  let(:path) { File.expand_path("../../CHANGELOG.adoc", __dir__) }
  let(:text) { File.read(path) }

  it "has no merge conflict markers" do
    expect(text).not_to match(/^(<{7}|={7}$|>{7})/)
  end

  it "uses the Eikogram::Emf namespace for NativeEngine" do
    expect(text).to include("`Eikogram::Emf::NativeEngine`")
    expect(text).not_to match(/(?<!Eikogram::)Emf::NativeEngine/)
  end

  it "lists the coverage.json release bullet once" do
    expect(text.scan("attaches its JSON to the GitHub release as `coverage.json`").size).to eq(1)
  end
end
