# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"

RSpec.describe "BinData font_body registration" do
  let(:lib) { File.expand_path("../../../lib", __dir__) }

  let(:ruby_command) { [RbConfig.ruby, "-W", "-I", lib, "-e"] }

  [
    ["EMF+ font before EMR font", "Eikogram::Emf::EmfPlus::Objects::Font; Eikogram::Emf::Emr::Binary::Records::CreateFontIndirectW"],
    ["EMR font before EMF+ font", "Eikogram::Emf::Emr::Binary::Records::CreateFontIndirectW; Eikogram::Emf::EmfPlus::Objects::Font"],
    ["EMR font file only, then EMF+ font, then record definition",
     "require 'eikogram/emf/emr/binary/font'; Eikogram::Emf::EmfPlus::Objects::Font; Eikogram::Emf::Emr::Binary::Records::CreateFontIndirectW"]
  ].each do |label, loader|
    it "binds the EMR record to the EMR body without a registry warning: #{label}" do
      script = "require 'eikogram/emf'; #{loader}; " \
               "puts Eikogram::Emf::Emr::Binary::Records::CreateFontIndirectW.new.body.class; " \
               "puts BinData::RegisteredClasses.lookup('Eikogram::Emf::Emr::Binary', 'font_body')"
      output, status = Open3.capture2e(*ruby_command, script)
      expect(status).to be_success
      expect(output).not_to include("replacing registered class")
      expect(output.lines.map(&:strip).last(2)).to eq(%w[Eikogram::Emf::Emr::Binary::FontBody Eikogram::Emf::Emr::Binary::FontBody])
    end
  end

  it "keeps the EMF+ body constants pointing at the EMF+ class" do
    script = "require 'eikogram/emf'; font = Eikogram::Emf::EmfPlus::Objects::Font; " \
             "puts font::BODY.name, font::FontBody.name, font::FontBody.superclass"
    output, status = Open3.capture2e(*ruby_command, script)
    expect(status).to be_success
    expect(output.lines.map(&:strip)).to eq(%w[Eikogram::Emf::EmfPlus::Objects::Font::FontBody
                                               Eikogram::Emf::EmfPlus::Objects::Font::FontBody Eikogram::Emf::EmfPlus::Records::Body])
  end

  it "loads every lib file with no registered-class replacement warning" do
    script = "require 'eikogram/emf'; Dir[File.join(ARGV[0], '**/*.rb')].sort.each { |f| require f }"
    output, status = Open3.capture2e(RbConfig.ruby, "-W", "-I", lib, "-e", script, lib)
    expect(status).to be_success
    expect(output).not_to include("replacing registered class")
  end

  context "with the native backend" do
    let(:library) { ENV.fetch("EMF_TEST_NATIVE_LIBRARY", "") }

    it "hydrates a font record after the EMF+ font class has loaded" do
      skip "set EMF_TEST_NATIVE_LIBRARY to test native" unless File.file?(library)
      script = "require 'eikogram/emf'; require 'eikogram/emf/native/font_fields'; Eikogram::Emf::EmfPlus::Objects::Font; " \
               "bytes = File.binread(ARGV[0]); m = Eikogram::Emf.parse(bytes); " \
               "abort m.errors.map(&:message).join(\"; \") unless m.errors.empty?; " \
               "abort 'round-trip drift' unless Eikogram::Emf.serialize(m) == bytes; puts bytes.bytesize"
      fixture = File.expand_path("../../fixtures/emf/test-000.emf", __dir__)
      output, status = Open3.capture2e({ "EMF_BACKEND" => "native", "EMF_NATIVE_LIBRARY" => library },
                                       RbConfig.ruby, "-I", lib, "-e", script, fixture)
      expect(status).to be_success, output
      expect(output.lines.last.strip).to eq(File.size(fixture).to_s)
    end
  end
end
