# frozen_string_literal: true

require "spec_helper"
require "json"
require "emf/lossiness"

RSpec.describe Emf::Lossiness do
  # test-030.emf: a 128-byte header, ten 12-byte EMR_SELECTOBJECT records and EMR_EOF.
  let(:metafile) { Emf.parse_file(metafile_path) }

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

    it "returns the same JSON on every call" do
      first = report.to_json
      second = described_class.report(Emf.parse_file(metafile_path), target: :svg).to_json
      expect(second).to eq(first)
    end

    it "serializes to the to_h structure with a stable key order" do
      data = JSON.parse(report.to_json)
      expect(data.keys).to eq(%w[target format totals entries])
      expect(data["entries"].first.keys).to eq(%w[format record offset status reason source])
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
    Emf::SpecSupport::FixturePath.fixture("emf", "test-030.emf")
  end
end
