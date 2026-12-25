# frozen_string_literal: true

require "spec_helper"

RSpec.describe "colour- and text-critical EMF fixtures" do
  dir = File.expand_path("fixtures/emf-color-text", __dir__)
  files = Dir.glob(File.join(dir, "*.emf"))
  readme = File.read(File.join(dir, "README.adoc"))

  it "holds 12 to 20 fixtures" do
    expect(files.size).to be_between(12, 20)
  end

  files.each do |path|
    name = File.basename(path)

    describe name do
      let(:bytes) { File.binread(path) }
      let(:metafile) { Eikogram::Emf.parse(bytes) }

      it "parses without errors" do
        expect(metafile.errors).to be_empty
      end

      it "serializes back to the same bytes" do
        expect(Eikogram::Emf.serialize(metafile)).to eq(bytes)
      end

      it "is listed in the README" do
        expect(readme).to include("`#{name}`")
      end
    end
  end
end
