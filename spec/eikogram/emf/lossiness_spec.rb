# frozen_string_literal: true

require "spec_helper"
require "json"
require "open3"
require "eikogram/emf/lossiness"

RSpec.describe Eikogram::Emf::Lossiness do
  # test-030.emf: a 128-byte header, ten 12-byte EMR_SELECTOBJECT records and EMR_EOF.
  let(:metafile) { Eikogram::Emf.parse_file(metafile_path) }

  describe ".report" do
    subject(:report) { described_class.report(metafile, target: :svg) }

    it "lists header, selects and the dropped EOF with offsets and reasons" do
      rows = report.entries.map { |entry| [entry.record, entry.offset, entry.status] }
      expect(rows.first).to eq(["Header", 0, "approximate"])
      expect(rows.last).to eq(["Eof", 248, "dropped"])
      expect(rows).to include(["SelectObject", 128, "approximate"])
      expect(report.entries.map(&:reason)).to all(be_a(String).and(satisfy { |r| !r.empty? }))
    end

    it "counts statuses in totals" do
      expect(report.totals).to include("dropped" => 1, "approximate" => 11)
    end

    it "numbers every entry by its position in the report" do
      expect(report.entries.map(&:index)).to eq((0..11).to_a)
      expect(report.to_h[:entries].map { |entry| entry[:index] }).to eq((0..11).to_a)
    end

    it "numbers EMF+ entries too, so entries without an offset keep a position" do
      plus_path = Eikogram::Emf::SpecSupport::FixturePath.fixture("emf", "test-184.emf")
      plus = described_class.report(Eikogram::Emf.parse_file(plus_path), target: :svg)
      expect(plus.entries.map(&:index)).to eq((0...plus.entries.size).to_a)
      expect(plus.entries.map(&:format)).to include("emf_plus")
    end

    it "returns the same JSON on every call" do
      first = report.to_json
      second = described_class.report(Eikogram::Emf.parse_file(metafile_path), target: :svg).to_json
      expect(second).to eq(first)
    end

    it "returns the same JSON from a separate process" do
      exe = File.expand_path("../../../exe/eikogram-emf", __dir__)
      out, status = Open3.capture2("ruby", exe, "lossiness", metafile_path, "--target", "svg", "--json")
      expect(status.exitstatus).to eq(0)
      expect(out.chomp).to eq(report.to_json)
    end

    it "pins the JSON form of the first and last entries" do
      data = JSON.parse(report.to_json)
      expect(data["entries"].first).to eq(
        "index" => 0, "format" => "emf", "record" => "Header", "offset" => 0, "status" => "approximate",
        "reason" => "Uses bounds and device metrics for viewport and coordinate mapping; " \
                    "other header fields are omitted.",
        "source" => nil
      )
      expect(data["entries"].last).to eq(
        "index" => 11, "format" => "emf", "record" => "Eof", "offset" => 248, "status" => "dropped",
        "reason" => "Ends the source stream and contributes no SVG content.", "source" => nil
      )
      expect(report.to_json).to start_with('{"target":"svg","format":"emf","totals":{')
    end

    it "serializes to the to_h structure with a stable key order" do
      data = JSON.parse(report.to_json)
      expect(data.keys).to eq(%w[target format totals entries])
      expect(data["entries"].first.keys).to eq(%w[index format record offset status reason source])
      expect(data).to eq(JSON.parse(JSON.generate(report.to_h)))
    end

    it "accepts the raster target" do
      expect(described_class.report(metafile, target: :raster).target).to eq("raster")
    end

    it "rejects an unknown target" do
      expect { described_class.report(metafile, target: :pdf) }.to raise_error(ArgumentError, /unknown target/)
    end
  end

  def metafile_path
    Eikogram::Emf::SpecSupport::FixturePath.fixture("emf", "test-030.emf")
  end
end
