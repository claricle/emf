# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/native"
require "eikogram/emf/native/abi"
require_relative "../../../support/record_library_context"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

RSpec.describe Eikogram::Emf::Native::Abi do
  let(:extension) { RbConfig::CONFIG.fetch("host_os").include?("darwin") ? "dylib" : "so" }
  # A shared library every Ruby has loaded and that exports no emf symbol.
  let(:unrelated) do
    dlext = RbConfig::CONFIG.fetch("DLEXT")
    $LOADED_FEATURES.filter_map do |feature|
      path = File.expand_path(feature)
      path if path.end_with?(".#{dlext}") && File.file?(path)
    end.first
  end

  describe ".detect" do
    include_context "with record ABI library"

    it "recognises the record ABI of the emf-rs library" do
      expect(described_class.detect(record_library)).to eq(described_class::RECORDS)
    end

    context "with a snapshot ABI library" do
      let(:snapshot_library) do
        ENV.fetch("EMF_TEST_NATIVE_LIBRARY") do
          File.expand_path("../../../../emf-rs/target/debug/libeikogram_emf_ffi.#{extension}", __dir__)
        end
      end

      before { skip "snapshot ABI library not built: #{snapshot_library}" unless File.file?(snapshot_library) }

      it "recognises the snapshot ABI by emf_abi_version, ahead of the record ABI" do
        expect(described_class.detect(snapshot_library)).to eq(described_class::SNAPSHOT)
      end
    end

    it "answers nil for a shared library that exports neither ABI" do
      skip "no loadable Ruby extension is loaded" unless unrelated

      expect(described_class.detect(unrelated)).to be_nil
    end

    it "reports a file that is not a shared library as unavailable" do
      Dir.mktmpdir("emf-abi-detect") do |directory|
        path = File.join(directory, "libeikogram_emf_ffi.#{extension}")
        File.binwrite(path, "not a shared library")
        expect { described_class.detect(path) }.to raise_error(Eikogram::Emf::Native::Unavailable, /could not load/)
      end
    end

    it "reports a missing library as unavailable" do
      path = File.join(Dir.mktmpdir("emf-abi-missing"), "libeikogram_emf_ffi.#{extension}")
      expect { described_class.detect(path) }.to raise_error(Eikogram::Emf::Native::Unavailable, /could not load/)
    end
  end

  describe "backend selection by ABI" do
    let(:script) do
      <<~SCRIPT
        require "json"
        require "eikogram/emf"
        bytes = File.binread("spec/fixtures/simple/image1.emf")
        begin
          parsed = Eikogram::Emf.parse(bytes)
          result = { "backend" => Eikogram::Emf.backend, "format" => parsed.format, "round_trip" => Eikogram::Emf.serialize(parsed) == bytes }
        rescue StandardError => e
          result = { "error" => e.class.name, "message" => e.message }
        end
        puts JSON.generate(result)
      SCRIPT
    end

    def run(backend, library)
      stdout, stderr, status = Open3.capture3(
        { "EMF_BACKEND" => backend, "EMF_NATIVE_LIBRARY" => library }, RbConfig.ruby, "-Ilib", "-e", script
      )
      expect(status.success?).to be(true), stderr
      JSON.parse(stdout)
    end

    context "with the record ABI library" do
      include_context "with record ABI library"

      it "selects the native backend for auto and reports the Ruby round trip" do
        %w[auto native].each do |backend|
          expect(run(backend, record_library)).to eq("backend" => "native", "format" => "emf_plus", "round_trip" => true)
        end
      end

      it "keeps the Ruby backend when Ruby is asked for" do
        expect(run("ruby", record_library)).to eq("backend" => "ruby", "format" => "emf_plus", "round_trip" => true)
      end
    end

    it "keeps Ruby, the default, when no library is installed" do
      %w[nil auto ruby].each do |backend|
        env = backend == "nil" ? nil : backend
        stdout, stderr, status = Open3.capture3(
          { "EMF_BACKEND" => env, "EMF_NATIVE_LIBRARY" => "" }, RbConfig.ruby, "-Ilib", "-e", script
        )
        expect(status.success?).to be(true), stderr
        expect(JSON.parse(stdout)).to eq("backend" => "ruby", "format" => "emf_plus", "round_trip" => true)
      end
    end

    it "falls back to Ruby in auto mode for a library that speaks neither ABI" do
      skip "no loadable Ruby extension is loaded" unless unrelated

      expect(run("auto", unrelated)).to eq("backend" => "ruby", "format" => "emf_plus", "round_trip" => true)
    end

    it "names, for each ABI, the symbols a library that speaks neither is missing" do
      skip "no loadable Ruby extension is loaded" unless unrelated

      expected = ["missing symbol emf_abi_version (snapshot ABI)",
                  "missing symbol emf_rs_version, emf_record_payload (record ABI)"]
      expect(described_class.missing_markers(unrelated)).to eq(expected)
    end

    it "names the unrecognised ABI when native is required" do
      skip "no loadable Ruby extension is loaded" unless unrelated

      result = run("native", unrelated)
      expect(result).to include("error" => "Eikogram::Emf::Native::Unavailable")
      expect(result.fetch("message")).to match(/unrecognised ABI \(/)
      expect(result.fetch("message")).to end_with(described_class.missing_markers(unrelated).join("; "))
    end

    it "reports a library that cannot load as unavailable, and falls back in auto mode" do
      Dir.mktmpdir("emf-abi-unloadable") do |directory|
        path = File.join(directory, "libeikogram_emf_ffi.#{extension}")
        File.binwrite(path, "not a shared library")
        expect(run("auto", path)).to eq("backend" => "ruby", "format" => "emf_plus", "round_trip" => true)
        expect(run("native", path)).to include("error" => "Eikogram::Emf::Native::Unavailable", "message" => /could not load/)
      end
    end
  end
end
