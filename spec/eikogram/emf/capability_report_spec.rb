# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/capability"
require "json"
require "tempfile"
require "yaml"

RSpec.describe Eikogram::Emf::Capability::Report do
  def fixture(*path)
    Eikogram::Emf.parse_file(File.expand_path(File.join("../../fixtures", *path), __dir__))
  end

  def rows(report, format = nil)
    entries = report.entries.select { |entry| format.nil? || entry.format == format }
    entries.map { |entry| [entry.record, entry.offset, entry.status] }
  end

  def totals(dropped: 0, approximate: 0, full: 0, unknown: 0)
    { "dropped" => dropped, "approximate" => approximate, "full" => full, "unknown" => unknown }
  end

  def test030_rows
    [["Header", 0, "approximate"]] +
      Array.new(10) { |index| ["SelectObject", 128 + (index * 12), "approximate"] } +
      [["Eof", 248, "dropped"]]
  end

  def ledger_without(group, name)
    ledger = YAML.safe_load_file(Eikogram::Emf::Capability::PATH)
    ledger.fetch("entries").fetch(group).delete(name)
    Tempfile.create(%w[ledger .yml]) do |file|
      file.write(YAML.dump(ledger))
      file.flush
      Eikogram::Emf::Capability.load(file.path)
    end
  end

  wmf_reason = "The renderer expects EMF header bounds and has no WMF visitor."

  %i[svg raster].each do |target|
    context "with target #{target}" do
      # standard-line.wmf: the 18-byte header, then MoveTo, an unregistered 0x7FFE record, LineTo and EOF.
      it "reports the WMF header and every WMF record as dropped" do
        report = described_class.call(fixture("wmf", "standard-line.wmf"), target: target)

        expect(report).to have_attributes(target: target.to_s, format: "wmf")
        expect(rows(report)).to eq([["Header", 0, "dropped"], ["MoveTo", 18, "dropped"], ["UnknownRecord", 28, "dropped"],
                                    ["LineTo", 38, "dropped"], ["Eof", 48, "dropped"]])
        expect(report.entries.map(&:format).uniq).to eq(["wmf"])
        expect(report.entries.map(&:reason).uniq).to eq([wmf_reason])
        expect(report.totals).to eq(totals(dropped: 5))
      end

      # placeable-line.wmf: the 22-byte placeable header, the 18-byte header, then the same four records at 40.
      it "reports the placeable header before the WMF header" do
        report = described_class.call(fixture("wmf", "placeable-line.wmf"), target: target)

        expect(rows(report)).to eq([["PlaceableHeader", 0, "dropped"], ["Header", 22, "dropped"],
                                    ["MoveTo", 40, "dropped"], ["UnknownRecord", 50, "dropped"],
                                    ["LineTo", 60, "dropped"], ["Eof", 70, "dropped"]])
        expect(report.entries.first.reason).to eq(Eikogram::Emf::Capability.lookup(:wmf, :PlaceableHeader, target)["reason"])
        expect(report.totals).to eq(totals(dropped: 6))
      end

      # test-030.emf: a 128-byte header, ten 12-byte EMR_SELECTOBJECT records and EMR_EOF.
      it "reports the EMF header and EMR records with their ledger statuses" do
        report = described_class.call(fixture("emf", "test-030.emf"), target: target)

        expect(report.format).to eq("emf")
        expect(rows(report)).to eq(test030_rows)
        expect(report.entries.first.reason).to eq(Eikogram::Emf::Capability.lookup(:emf, :Header, target)["reason"])
        expect(report.totals).to eq(totals(approximate: 11, dropped: 1))
      end

      # test-184.emf: 50 EMR records (header included; 16 EMR_COMMENT) and 12 EMF+
      # records in six EMF+ comments.
      it "reports both the EMR records and the EMF+ stream of an EMF+ file" do
        report = described_class.call(fixture("emf", "test-184.emf"), target: target)

        expect(report.format).to eq("emf_plus")
        expect(report.entries.size).to eq(62)
        expect(report.entries.count { |entry| entry.format == "emf" }).to eq(50)
        expect(rows(report, "emf").first(5)).to eq([["Header", 0, "approximate"], ["Comment", 108, "dropped"],
                                                    ["Comment", 152, "dropped"], ["Comment", 244, "dropped"],
                                                    ["Comment", 284, "dropped"]])
        expect(rows(report, "emf").values_at(23, 26, 27, 31, 46, 49)).to eq(
          [["CreateFontIndirectW", 800, "approximate"], ["SetBkMode", 1192, "approximate"], ["SetTextColor", 1204, "full"],
           ["DeleteObject", 1360, "full"], ["BitBlt", 2208, "approximate"], ["Eof", 2348, "dropped"]]
        )
        plus = [["Header", 124], ["SetPixelOffsetMode", 168], ["SetAntiAliasMode", 180], ["SetCompositingQuality", 192],
                ["SetPageTransform", 204], ["SetInterpolationMode", 220], ["GetDC", 232], ["SetWorldTransform", 300],
                ["FillRects", 336], ["GetDC", 588], ["SetWorldTransform", 2152], ["EndOfFile", 2336]]
        expect(rows(report, "emf_plus")).to eq(plus.map { |name, offset| [name, offset, "dropped"] })
        expect(report.totals).to eq(totals(dropped: 31, approximate: 27, full: 4))
      end

      it "reports a record missing from the ledger as unknown instead of raising" do
        ledger = ledger_without("emf", "SelectObject")
        report = described_class.call(fixture("emf", "test-030.emf"), target: target, ledger: ledger)

        missing = report.entries.select { |entry| entry.record == "SelectObject" }
        expect(missing.size).to eq(10)
        expect(missing).to all(have_attributes(format: "emf", status: "unknown",
                                               reason: described_class::UNLISTED, source: nil))
        expect(report.totals).to eq(totals(approximate: 1, dropped: 1, unknown: 10))
      end
    end
  end

  it "serializes to a hash with a stable key order for JSON" do
    report = described_class.call(fixture("emf", "test-030.emf"), target: "svg")
    hash = report.to_h

    expect(hash.keys).to eq(%i[target format totals entries])
    expect(hash[:totals].keys).to eq(%w[dropped approximate full unknown])
    expect(hash[:entries].first).to eq(format: "emf", record: "Header", offset: 0, status: "approximate",
                                       reason: Eikogram::Emf::Capability.lookup(:emf, :Header, :svg)["reason"], source: nil)
    expect(hash[:entries].map(&:keys).uniq).to eq([%i[format record offset status reason source]])
    expect(JSON.parse(JSON.generate(hash))).to include("target" => "svg", "format" => "emf",
                                                       "totals" => totals(approximate: 11, dropped: 1))
  end

  it "freezes the report, its entries and its totals" do
    report = described_class.call(fixture("wmf", "standard-line.wmf"), target: :raster)

    expect([report, report.entries, report.totals, *report.entries]).to all(be_frozen)
  end

  it "rejects an unknown target" do
    expect { described_class.call(fixture("wmf", "standard-line.wmf"), target: :pdf) }
      .to raise_error(ArgumentError, /unknown target "pdf"/)
  end
end
