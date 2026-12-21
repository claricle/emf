# frozen_string_literal: true

require "spec_helper"
require "eikogram/emf/capability"
require "tempfile"
require "yaml"

RSpec.describe Eikogram::Emf::Capability do
  def wmf_record_classes
    wmf = Eikogram::Emf::Wmf
    records = Eikogram::Emf::Model::Wmf::Records
    maps = %i[FIXED_RECORDS POINT_ARRAY_RECORDS STATE_RECORDS OBJECT_RECORDS]
    codecs = %i[PaletteCodec RegionCodec BrushCodec BitmapCodec GeometryCodec DcEscapeCodec]
    maps.flat_map { |name| wmf::Binary.const_get(name).values } +
      codecs.flat_map { |name| wmf.const_get(name)::RECORDS.values } +
      [records::Eof, records::CreateFontIndirect, records::TextOut, records::ExtTextOut]
  end

  it "covers every registered WMF, EMF and EMF+ record for both conversion targets" do
    inventories = {
      wmf: wmf_record_classes.map { |klass| klass.name.split("::").last },
      emf: [:Header, *Eikogram::Emf::Emr::Binary::Records::TYPE_TO_NAME.values],
      emf_plus: Eikogram::Emf::EmfPlus::Records.registry.values.map { |klass| klass.name.split("::").last }
    }
    missing = inventories.flat_map do |format, names|
      names.product(%i[svg raster]).filter_map do |name, target|
        "#{format}.#{name}.#{target}" unless described_class.lookup(format, name, target)
      end
    end

    expect(missing).to be_empty
  end

  it "looks up record and feature statuses independently" do
    expect(described_class.lookup(:emf, :BitBlt, :svg)).to include("status" => "approximate")
    expect(described_class.lookup(:features, "emf.BitBlt.0x00660046", :raster)).to include("status" => "dropped")
    expect(described_class.lookup(:emf_plus, :DrawImage, :svg)).to include("status" => "dropped")
    expect(described_class.lookup(:emf, :Nonexistent, :svg)).to be_nil
  end

  it "rejects invalid ledger syntax" do
    Tempfile.create do |file|
      file.write("entries: [")
      file.flush
      expect { described_class.load(file.path) }.to raise_error(ArgumentError, /invalid capability ledger/)
    end
  end

  it "ships the ledger and ties it to the downstream golden pin" do
    gemspec = Gem::Specification.load("eikogram-emf.gemspec")
    expect(gemspec.files).to include("lib/eikogram/emf/capability/ledger.yml")

    pin = File.read("script/downstream_native_goldens")[/PINNED_REVISION = "([0-9a-f]{40})"/, 1]
    baseline = YAML.safe_load_file(described_class::PATH).fetch("baseline")
    expect(pin).to match(/\A[0-9a-f]{40}\z/)
    expect(baseline.fetch("svg")).to eq("converter" => "emfsvg", "revision" => pin)
    expect(baseline.fetch("raster")).to include("converter" => "svgpng", "revision" => a_string_matching(/\A[0-9a-f]{40}\z/))
  end

  {
    missing_target: [->(entry) { entry.delete("raster") }, /expected svg and raster/],
    invalid_status: [->(entry) { entry["svg"]["status"] = "unknown" }, /valid status/],
    blank_reason: [->(entry) { entry["svg"]["reason"] = " " }, /nonempty reason/],
    raster_improvement: [->(entry) { entry["raster"]["status"] = "full" }, /cannot improve/],
    unsourced_loss: [->(entry) { entry["raster"]["status"] = "dropped" }, /requires a source/]
  }.each do |case_name, (mutation, error)|
    it "rejects #{case_name.to_s.tr('_', ' ')}" do
      ledger = YAML.safe_load_file(described_class::PATH)
      entry = ledger.dig("entries", "emf", "BitBlt")
      mutation.call(entry)
      Tempfile.create do |file|
        file.write(YAML.dump(ledger))
        file.flush
        expect { described_class.load(file.path) }.to raise_error(ArgumentError, error)
      end
    end
  end
end
