# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/native/record_library"
require_relative "../../../support/record_library_context"
require_relative "../../../support/native_corpus_parity"
require_relative "../../../support/malformed_parity"
require "digest"
require "json"

# The record ABI backend across the whole fixture corpus. Every fixture runs in
# its own process under each backend and is observed through the canonical
# walkers the snapshot ABI acceptance uses, so a difference anywhere in the
# model, the diagnostics, the visitors or the serialization fails here.
RSpec.describe "Record ABI corpus parity" do
  include_context "with record ABI library"

  root = File.expand_path("../../../..", __dir__)
  manifest = JSON.parse(File.read(File.join(root, "spec/fixtures/manifest.json")))
  valid = NativeCorpusParity.entries(manifest)
  corrupt = MalformedParity.entries(manifest)

  let(:library) { Eikogram::Emf::Native::RecordLibrary.new(record_library) }
  let(:valid_runner) { NativeCorpusParity::Runner.new(root: root, library: record_library) }
  let(:corrupt_runner) { MalformedParity::Runner.new(root: root, library: record_library) }

  it "covers the 208 valid fixtures and the 21 corrupt ones" do
    expect(valid.size).to eq(208)
    expect(corrupt.size).to eq(21)
  end

  valid.each do |entry|
    it "matches the Ruby backend on #{entry.fetch('path')}" do
      path = File.join(root, entry.fetch("path"))
      bytes = File.binread(path)
      expect(Digest::SHA256.hexdigest(bytes)).to eq(entry.fetch("sha256"))
      # The framer accepts the file, so the native backend built its model from
      # native framing and did not hand the input to the Ruby parser.
      expect { library.document(bytes) { nil } }.not_to raise_error
      verdict = valid_runner.call(path)
      expect(verdict).not_to have_key("failure"), verdict["failure"]
      expect(verdict.fetch("records")).to be_positive
    end
  end

  NativeCorpusParity::EDIT_FIXTURES.each do |shape, fixture|
    it "matches the Ruby backend on live #{shape} wire edits" do
      verdict = valid_runner.call(File.join(root, "spec/fixtures", fixture), shape)
      expect(verdict).not_to have_key("failure"), verdict["failure"]
      expect(verdict.fetch("shape")).to eq(shape)
    end
  end

  corrupt.each do |entry|
    it "keeps the Ruby backend's outcome on #{entry.fetch('path')}" do
      path = File.join(root, entry.fetch("path"))
      ruby = corrupt_runner.call(path, "ruby")
      native = corrupt_runner.call(path, "native")
      expect(ruby.fetch("outcome")).to eq(entry.fetch("outcome"))
      expect(native).to eq(ruby), BackendParity.differences(ruby, native).join(", ")
      expect(native.fetch("serialized").fetch("equals_input")).to be(true) unless native.fetch("outcome") == "format_error"
    end
  end

  it "keeps the Ruby backend's outcome on the recovery input outside the manifest" do
    path = File.join(root, "spec/fixtures/diagnostics/recovery.bin")
    bytes = File.binread(path)
    expect { library.document(bytes) { nil } }.to raise_error(Eikogram::Emf::Native::RecordLibrary::Refused)
    native = with_backend("native") { MalformedParity.observe(bytes) }
    ruby = with_backend("ruby") { MalformedParity.observe(bytes) }
    expect(native).to eq(ruby)
    expect(native.fetch("errors").length).to eq(3)
  end

  def with_backend(backend)
    previous = ENV.to_h.slice("EMF_BACKEND", "EMF_NATIVE_LIBRARY")
    ENV["EMF_BACKEND"] = backend
    ENV["EMF_NATIVE_LIBRARY"] = record_library
    yield
  ensure
    %w[EMF_BACKEND EMF_NATIVE_LIBRARY].each { |key| ENV[key] = previous[key] }
  end
end
