# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe Emf::Coverage do
  let(:report) { described_class.report }

  it "has wmf, emf and emf_plus sections" do
    expect(report.keys).to eq(%i[wmf emf emf_plus])
  end

  it "lists each spec record once, with no duplicate codes or names" do
    report.each_value do |section|
      records = section[:records]
      expect(records.map { |r| r[:code] }).to eq(records.map { |r| r[:code] }.uniq)
      expect(records.map { |r| r[:name] }).to eq(records.map { |r| r[:name] }.uniq)
      expect(section[:totals][:total]).to eq(records.size)
    end
  end

  it "covers every MS-EMF type code" do
    codes = Emf::Emr::Binary::TypeCodes.constants.map { |c| Emf::Emr::Binary::TypeCodes.const_get(c) }
    expect(codes).to eq(codes.uniq)
    expect(report[:emf][:records].map { |r| r[:code] }).to match_array(codes)
    expect(report[:emf][:totals][:total]).to eq(codes.size)
  end

  it "covers every MS-WMF and MS-EMFPLUS record type of its tables" do
    expect(report[:wmf][:records].map { |r| r[:code] }).to match_array(described_class::WMF_TYPES.values)
    expect(report[:emf_plus][:records].map { |r| r[:code] }).to match_array(described_class::EMF_PLUS_TYPES.values)
    expect(described_class::WMF_TYPES.values).to eq(described_class::WMF_TYPES.values.uniq)
    expect(described_class::EMF_PLUS_TYPES.values).to eq(described_class::EMF_PLUS_TYPES.values.uniq)
  end

  it "knows every registered EMF+ class and every typed WMF function" do
    expect(Emf::EmfPlus::Records.registry.keys - described_class::EMF_PLUS_TYPES.values).to be_empty
    typed = report[:wmf][:records].select { |r| r[:modeled] }.map { |r| r[:code] & 0xFF }
    expect(Emf::Wmf::Binary::TYPED_FUNCTIONS - typed).to be_empty
  end

  it "counts a body-only record such as GlsRecord as opaque" do
    gls = report[:emf][:records].find { |r| r[:name] == "GLSRECORD" }
    expect(gls).to include(parsed: true, modeled: false, serialized: false, opaque: true)
  end

  it "counts a typed record such as RECTANGLE as modeled and serialized" do
    rect = report[:emf][:records].find { |r| r[:name] == "RECTANGLE" }
    expect(rect).to include(parsed: true, modeled: true, serialized: true, opaque: false)
  end

  it "keeps totals consistent with the per-record flags" do
    report.each_value do |section|
      t = section[:totals]
      expect(t[:modeled] + t[:opaque]).to eq(t[:total])
      expect(t[:parsed]).to be >= t[:modeled]
    end
  end

  it "renders JSON and a markdown summary" do
    expect(JSON.parse(described_class.json_report).keys).to eq(%w[wmf emf emf_plus])
    expect(described_class.to_markdown).to include("| emf_plus |")
  end
end
