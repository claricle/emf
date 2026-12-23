# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

# docs/canonical-serialization.adoc, Principles: canonical output is idempotent
# and the same model gives the same bytes on every backend.
RSpec.describe "Canonical serialization idempotence" do
  fixture_paths = %w[emf emf-ea wmf simple].flat_map do |dir|
    Dir.glob(Eikogram::Emf::SpecSupport::FixturePath.fixture(dir, "*.{emf,wmf}"))
  end.sort

  def with_backend(name)
    previous = ENV.fetch("EMF_BACKEND", nil)
    ENV["EMF_BACKEND"] = name
    yield
  ensure
    previous ? ENV["EMF_BACKEND"] = previous : ENV.delete("EMF_BACKEND")
  end

  def native_available?
    with_backend("native") { Eikogram::Emf.backend }
    true
  rescue Eikogram::Emf::Native::Unavailable
    false
  end

  def canonical(bytes)
    Eikogram::Emf.serialize(Eikogram::Emf.parse(bytes), canonical: true)
  end

  it "finds fixtures to check" do
    expect(fixture_paths).not_to be_empty
  end

  fixture_paths.each do |path|
    name = path.sub(%r{.*/fixtures/}, "")

    it "serializes #{name} canonically and idempotently" do
      bytes = File.binread(path)
      once = canonical(bytes)
      expect(canonical(once)).to eq(once)
    end

    it "gives identical canonical bytes for #{name} from the Ruby and native parsers" do
      skip "native backend unavailable" unless native_available?

      bytes = File.binread(path)
      ruby = with_backend("ruby") { canonical(bytes) }
      native = with_backend("native") { canonical(bytes) }
      expect(native).to eq(ruby)
    end
  end

  describe "the canonical: keyword on Emf.serialize" do
    let(:model) { Eikogram::Emf.parse_file(Eikogram::Emf::SpecSupport::FixturePath.fixture("simple", "image1.emf")) }

    around { |example| with_backend("ruby") { example.run } }

    it "gives the plain serializer's bytes without the keyword" do
      expect(Eikogram::Emf.serialize(model)).to eq(Eikogram::Emf::Emr::Serializer.call(model))
    end

    it "gives the canonical serializer's bytes with canonical: true" do
      expect(Eikogram::Emf.serialize(model, canonical: true))
        .to eq(Eikogram::Emf::Emr::Serializer.call(model, canonical: true))
    end

    it "serializes WMF with canonical: true" do
      wmf = Eikogram::Emf.parse_file(fixture_paths.find { |path| path.end_with?(".wmf") })
      expect(Eikogram::Emf.serialize(wmf, canonical: true)).to eq(Eikogram::Emf::Wmf::Serializer.call(wmf, canonical: true))
    end

    it "writes canonical bytes through Emf.serialize_file" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "canonical.emf")
        Eikogram::Emf.serialize_file(model, path, canonical: true)
        expect(File.binread(path)).to eq(Eikogram::Emf::Emr::Serializer.call(model, canonical: true))
      end
    end

    it "is passed on by the native adapter's serialize" do
      adapter = Eikogram::Emf::Native::Adapter.allocate
      expect(adapter.serialize(model, canonical: true)).to eq(Eikogram::Emf::Emr::Serializer.call(model, canonical: true))
      expect(adapter.serialize(model)).to eq(Eikogram::Emf::Emr::Serializer.call(model))
    end
  end
end
