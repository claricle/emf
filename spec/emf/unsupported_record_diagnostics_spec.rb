# frozen_string_literal: true

require "spec_helper"
require_relative "../support/native_library_context"
require_relative "../support/native_wmf"
require_relative "conformance/support/emf_plus_builder"

RSpec.describe "Unsupported record diagnostics" do
  include NativeWmfSupport

  let(:plus) { Emf::SpecSupport::EmfPlusBuilder }
  let(:wmf) do
    native_wmf_bytes([native_wmf_record(0x0214, [3, 7].pack("s<2")), native_wmf_record(0x80FE, "abcd"),
                      native_wmf_record(0xAB00, "efgh")], placeable: true)
  end
  let(:emf_plus) do
    comments = [plus.comment(plus.header, plus.record(0x7FFF, body: "abcd")),
                plus.comment(plus.record(0x4037), plus.eof)]
    Emf::SpecSupport::CraftedEmf.build(records: comments)
  end
  let(:wmf_diagnostics) do
    [
      { record_index: 2, record_code: 0x80FE, record_type: "WMF_UNKNOWN(0x80FE)", byte_offset: 50, disposition: :preserved_raw },
      { record_index: 3, record_code: 0xAB00, record_type: "WMF_UNKNOWN(0xAB00)", byte_offset: 60, disposition: :preserved_raw }
    ]
  end
  let(:emf_plus_diagnostics) do
    [
      { record_index: 1, record_code: 0x7FFF, record_type: "EMFPLUS_UNKNOWN(0x7FFF)", byte_offset: 132, disposition: :preserved_raw },
      { record_index: 2, record_code: 0x4037, record_type: "EmfPlusStrokeFillPath", byte_offset: 164, disposition: :preserved_raw }
    ]
  end

  def expect_diagnostics(bytes, expected)
    metafile = Emf.parse(bytes)
    expect(metafile.diagnostics).to all(be_a(Emf::Model::Diagnostic).and(be_frozen))
    expect(metafile.diagnostics.map(&:to_h)).to eq(expected)
    expect(metafile.errors).to be_empty
    expect(Emf.serialize(metafile)).to eq(bytes)
  end

  def with_backend(backend, library = nil)
    previous = ENV.to_h.slice("EMF_BACKEND", "EMF_NATIVE_LIBRARY")
    ENV["EMF_BACKEND"] = backend
    ENV["EMF_NATIVE_LIBRARY"] = library
    yield
  ensure
    %w[EMF_BACKEND EMF_NATIVE_LIBRARY].each { |key| ENV[key] = previous[key] }
  end

  it "reports preserved WMF records with their full function words and file offsets" do
    with_backend("ruby") { expect_diagnostics(wmf, wmf_diagnostics) }
  end

  it "reports preserved EMF+ records across comments with their file offsets" do
    with_backend("ruby") { expect_diagnostics(emf_plus, emf_plus_diagnostics) }
  end

  context "with installed native backend" do
    include_context "with native library"

    it "reports the same WMF diagnostics from the native snapshot" do
      expect(Emf::Wmf::Parser).not_to receive(:call)
      with_backend("native", library) { expect_diagnostics(wmf, wmf_diagnostics) }
    end

    it "reports the same EMF+ diagnostics from the native snapshot" do
      expect(Emf::Emr::Parser).not_to receive(:call)
      with_backend("native", library) { expect_diagnostics(emf_plus, emf_plus_diagnostics) }
    end
  end
end
