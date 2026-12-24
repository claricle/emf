# frozen_string_literal: true

require "spec_helper"
require "open3"
require "json"
require "eikogram/emf/capability"

RSpec.describe "exe/eikogram-emf CLI" do
  let(:exe) { File.expand_path("../../../exe/eikogram-emf", __dir__) }
  let(:fixture) { Eikogram::Emf::SpecSupport::FixturePath.fixture("simple", "image1.emf") }
  let(:corrupted) do
    Dir.glob(Eikogram::Emf::SpecSupport::FixturePath.fixture("emf-corrupted", "*.emf")).first
  end

  def run(*args)
    Open3.capture3("ruby", exe, *args)
  end

  describe "version" do
    it "prints the version" do
      out, _, status = run("version")
      expect(status.exitstatus).to eq(0)
      expect(out).to match(/^eikogram-emf \d+\.\d+\.\d+/)
    end

    it "also responds to --version and -v" do
      out1, = run("--version")
      out2, = run("-v")
      expect(out1).to eq(out2)
      expect(out1).to match(/^eikogram-emf \d/)
    end
  end

  describe "help" do
    it "prints usage" do
      out, _, status = run("help")
      expect(status.exitstatus).to eq(0)
      expect(out).to include("Usage:")
      expect(out).to include("eikogram-emf info FILE")
    end

    it "aligns every description with the same column" do
      out, = run("help")
      lines = out.lines.map(&:chomp)
      column = lines.find { |l| l.include?("emf version") }.index("Print the version")
      expect(lines.find { |l| l.include?("emf help") }.index("Show this message")).to eq(column)
      expect(lines.find { |l| l.include?("Report what converting") }.index("Report what")).to eq(column)
    end

    it "is the default when no command given" do
      out, = run
      expect(out).to include("Usage:")
    end
  end

  describe "info" do
    it "prints metafile summary" do
      out, _, status = run("info", fixture)
      expect(status.exitstatus).to eq(0)
      expect(out).to include("Format:")
      expect(out).to include("Records:")
      expect(out).to match(/Bounds:/)
    end

    it "exits 2 when FILE is missing" do
      _, err, status = run("info")
      expect(status.exitstatus).to eq(2)
      expect(err).to match(/missing FILE/i)
    end
  end

  describe "validate" do
    it "exits 0 on a clean fixture" do
      out, _, status = run("validate", fixture)
      expect(status.exitstatus).to eq(0)
      expect(out).to match(/OK:/)
    end
  end

  describe "round-trip" do
    it "confirms byte-identical round-trip" do
      out, _, status = run("round-trip", fixture)
      expect(status.exitstatus).to eq(0)
      expect(out).to match(/byte-identical/i)
    end
  end

  describe "stats" do
    it "produces a record-type histogram" do
      out, _, status = run("stats", fixture)
      expect(status.exitstatus).to eq(0)
      expect(out).to include("Total:")
      expect(out).to include("WireAdapter")
    end
  end

  describe "dump" do
    it "produces a record-by-record dump" do
      out, _, status = run("dump", fixture)
      expect(status.exitstatus).to eq(0)
      expect(out).to include("Metafile format=")
      expect(out).to include("Header:")
    end
  end

  describe "lossiness" do
    let(:wmf) { Eikogram::Emf::SpecSupport::FixturePath.fixture("wmf", "placeable-line.wmf") }

    it "prints JSON equal to the Lossiness report for an EMF and a WMF" do
      [fixture, wmf].each do |path|
        out, _, status = run("lossiness", path, "--target", "svg", "--json")
        expect(status.exitstatus).to eq(0)
        expected = Eikogram::Emf::Lossiness.report(Eikogram::Emf.parse_file(path), target: :svg).to_h
        expect(JSON.parse(out)).to eq(JSON.parse(JSON.generate(expected)))
        expect(JSON.parse(out).keys).to eq(%w[target format totals entries])
      end
    end

    %w[svg raster].each do |target|
      it "prints the report as JSON for #{target}" do
        out, _, status = run("lossiness", fixture, "--target", target, "--json")
        expect(status.exitstatus).to eq(0)
        data = JSON.parse(out)
        expect(data.keys).to eq(%w[target format totals entries])
        expect(data["target"]).to eq(target)
        expect(data["format"]).to eq(Eikogram::Emf.parse_file(fixture).format.to_s)
        expect(data["totals"].values.sum).to eq(data["entries"].size)
      end
    end

    it "prints totals as text" do
      out, _, status = run("lossiness", fixture, "--target", "svg")
      expect(status.exitstatus).to eq(0)
      expect(out).to include("Target:", "Dropped:", "Approximate:")
    end

    it "separates every label from its value and aligns the values" do
      out, = run("lossiness", fixture, "--target", "svg")
      rows = out.lines.map(&:chomp).grep(/\A(Target|Format|Dropped|Approximate|Full|Unknown):/)
      expect(rows.size).to eq(6)
      expect(rows).to all(match(/\A\w+: +\S/))
      expect(rows.map { |r| r[/\A\w+: +/].size }.uniq.size).to eq(1)
    end

    it "exits 2 without a valid target" do
      _, err, status = run("lossiness", fixture)
      expect(status.exitstatus).to eq(2)
      expect(err).to match(/--target/)
      _, _, status = run("lossiness", fixture, "--target", "pdf")
      expect(status.exitstatus).to eq(2)
    end

    it "exits 2 when FILE is missing" do
      _, err, status = run("lossiness", "--target", "svg")
      expect(status.exitstatus).to eq(2)
      expect(err).to match(/missing FILE/i)
    end

    it "prints the typed error for an unparseable file" do
      _, err, status = run("lossiness", File.expand_path("../../../README.adoc", __dir__), "--target", "svg")
      expect(status.exitstatus).to eq(1)
      expect(err).to match(/Emf::\w*Error/)
    end

    it "exits 1 when the file does not exist" do
      _, err, status = run("lossiness", "/nonexistent.emf", "--target", "svg", "--json")
      expect(status.exitstatus).to eq(1)
      expect(err).to match(/eikogram-emf:/)
    end
  end

  describe "unknown command" do
    it "exits 1 with a helpful message" do
      _, err, status = run("bogus-command")
      expect(status.exitstatus).to eq(1)
      expect(err).to match(/unknown command/i)
    end
  end
end
