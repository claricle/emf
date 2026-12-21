# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Emf do
  it "exposes a VERSION constant" do
    expect(Eikogram::Emf::VERSION).to match(/\A\d+\.\d+\.\d+/)
  end

  it "is a module" do
    expect(Eikogram::Emf).to be_a(Module)
  end

  describe "error hierarchy" do
    it "has Eikogram::Emf::Error as the base" do
      expect(Eikogram::Emf::Error).to be < StandardError
    end

    it "has Eikogram::Emf::FormatError as a subclass" do
      expect(Eikogram::Emf::FormatError).to be < Eikogram::Emf::Error
    end

    it "has Eikogram::Emf::ParseError as a subclass with offset and record_code" do
      expect(Eikogram::Emf::ParseError).to be < Eikogram::Emf::Error
      err = Eikogram::Emf::ParseError.new(offset: 100, record_code: 99, message: "boom")
      expect(err.offset).to eq(100)
      expect(err.record_code).to eq(99)
      expect(err.message).to eq("boom")
    end

    it "has Eikogram::Emf::SerializeError as a subclass" do
      expect(Eikogram::Emf::SerializeError).to be < Eikogram::Emf::Error
    end
  end

  describe ".parse" do
    it "parses a real EMF fixture" do
      bytes = Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf")
      mf = described_class.parse(bytes)
      expect(mf).to be_a(Eikogram::Emf::Model::Metafile)
    end

    it "raises FormatError for non-EMF/WMF input" do
      expect { described_class.parse("hello, world!") }.to raise_error(Eikogram::Emf::FormatError)
    end
  end

  describe ".serialize" do
    it "round-trips a real EMF fixture byte-identically" do
      bytes = Eikogram::Emf::SpecSupport::FixturePath.read_fixture("simple", "image1.emf")
      mf = described_class.parse(bytes)
      expect(described_class.serialize(mf)).to eq(bytes)
    end
  end
end
