# frozen_string_literal: true

require "spec_helper"
require "json"
require "open3"
require "tmpdir"
require "fileutils"
require "rake"
load File.expand_path("../../script/record_coverage", __dir__)

RSpec.describe RecordCoverage do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:plan) { File.read(File.join(root, "TODO.plan/11-record-coverage.md")) }
  let(:registry) { File.read(File.join(root, "lib/emf/emr/binary/records.rb")) }
  let(:codes) { File.read(File.join(root, "lib/emf/emr/binary/type_codes.rb")) }

  it "matches every autoloaded class, constant and wire source, including Raw" do
    expect(described_class.new(root).errors).to eq([])
  end

  it "rejects the historical SetDIBitsToDevice spelling without losing other rows" do
    altered = plan.sub("`SetDibitsToDevice`", "`SetDIBitsToDevice`")
    expect(altered).not_to eq(plan)
    expect(described_class.new(root, plan: altered).errors).to contain_exactly(
      "missing inventory class SetDibitsToDevice", "unknown inventory class SetDIBitsToDevice"
    )
  end

  it "rejects missing, extra and duplicate inventory rows" do
    row = plan.lines.find { |line| line.start_with?("| `Eof`") }
    expect(described_class.new(root, plan: plan.sub(row, "")).errors).to eq(["missing inventory class Eof"])
    expect(described_class.new(root, plan: plan + row).errors).to eq(["duplicate inventory class Eof"])
    expect(described_class.new(root, plan: plan + row.sub("`Eof`", "`Invented`")).errors).to eq(["unknown inventory class Invented"])
  end

  it "rejects constant and source-link drift independently" do
    expect(described_class.new(root, plan: plan.sub("`EOF`", "`HEADER`")).errors).to eq(["wrong type-code constant for Eof: HEADER"])
    altered = plan.sub("../lib/emf/emr/binary/records/eof.rb", "../lib/missing.rb")
    expect(described_class.new(root, plan: altered).errors).to eq(["wrong source path for Eof: ../lib/missing.rb"])
  end

  it "detects numeric collisions before a Ruby registry hash can overwrite an entry" do
    # HEADER is not a registered record, so collide with POLYBEZIER (2).
    altered = codes.sub(/EOF\s*=\s*14/, "EOF = 2")
    expect(altered).not_to eq(codes)
    expect(described_class.new(root, type_codes: altered).errors).to eq(["duplicate numeric type code 2"])
  end

  it "rejects a newly registered class absent from the inventory" do
    altered = "#{registry}\nautoload :Added, \"emf/emr/binary/records/added\"\nBinary::TypeCodes::HEADER => :Added,\n"
    expect(described_class.new(root, registry: altered).errors).to eq(["missing inventory class Added"])
  end

  it "does not turn bounded progress into a semantic completion assertion" do
    expect(described_class.new(root, plan: plan.gsub("In progress", "Not started")).errors).to eq([])
  end

  it "rejects undefined constants and unregistered autoloads" do
    altered = codes.sub(/EOF\s*=\s*14/, "")
    expect(described_class.new(root, type_codes: altered).errors).to eq(["undefined type-code constant EOF"])
    altered = registry.sub(/\s*Binary::TypeCodes::EOF\s*=>\s*:Eof,/, "")
    expect(described_class.new(root, registry: altered).errors).to contain_exactly(
      "autoload without registration Eof", "wrong type-code constant for Eof: EOF"
    )
  end

  it "fails closed when a registry declaration no longer matches the literal extractor" do
    altered = registry.sub('autoload :Eof, "emf/emr/binary/records/eof"', 'autoload(:Eof, "emf/emr/binary/records/eof")')
    expect(altered).not_to eq(registry)
    expect(described_class.new(root, registry: altered).errors).to include("unsupported registry declaration syntax")
  end

  describe "coverage counters" do
    let(:expected) do
      {
        "wmf" => { "spec_total" => 70, "typed" => 70, "serializable" => 70, "raw_unknown_only" => 0 },
        "emf" => { "spec_total" => 119, "typed" => 119, "serializable" => 119, "raw_unknown_only" => 0 },
        "emf_plus" => {
          "records" => { "spec_total" => 58, "typed" => 54, "serializable" => 54, "raw_unknown_only" => 4 },
          "objects" => { "spec_total" => 9, "typed" => 9, "serializable" => 9, "raw_unknown_only" => 0 }
        }
      }
    end

    it "prints only JSON with measured counts for all four inventories" do
      output, error, status = Open3.capture3(RbConfig.ruby, File.join(root, "script/record_coverage"), "--json")
      expect(status.exitstatus).to eq(0)
      expect(error).to eq("")
      expect(JSON.parse(output)).to eq(expected)
    end

    it "keeps the default identity-check output and success status" do
      output, error, status = Open3.capture3(RbConfig.ruby, File.join(root, "script/record_coverage"))
      expect(status.exitstatus).to eq(0)
      expect(error).to eq("")
      expect(output).to eq("Record coverage inventory matches registry (identity only; semantic and corpus coverage remain separate).\n")
    end

    it "keeps identity failures fatal in both modes without emitting a report" do
      Dir.mktmpdir do |directory|
        FileUtils.mkdir_p([File.join(directory, "script"), File.join(directory, "TODO.plan")])
        FileUtils.cp(File.join(root, "script/record_coverage"), File.join(directory, "script/record_coverage"))
        File.symlink(File.join(root, "lib"), File.join(directory, "lib"))
        File.write(File.join(directory, "TODO.plan/11-record-coverage.md"), plan.sub("`Eof`", "`Missing`"))
        [[], ["--json"]].each do |arguments|
          output, error, status = Open3.capture3(RbConfig.ruby, File.join(directory, "script/record_coverage"), *arguments)
          expect(status.exitstatus).to eq(1)
          expect(output).to eq("")
          expect(error).to include("missing inventory class Eof", "unknown inventory class Missing")
        end
      end
    end

    it "measures missing registrations independently of the specification totals" do
      counter = described_class::Counters.new(root)
      records = Emf::EmfPlus::Records
      allow(records).to receive(:registry).and_return(records.registry.except(0x4001))
      expect(counter.report.dig(:emf_plus, :records)).to eq(
        spec_total: 58, typed: 53, serializable: 53, raw_unknown_only: 5
      )
    end

    it "does not count a registered class without a writer as serializable" do
      counter = described_class::Counters.new(root)
      records = Emf::EmfPlus::Records
      allow(records).to receive(:registry).and_return(records.registry.merge(0x4001 => Class.new))
      expect(counter.report.dig(:emf_plus, :records)).to eq(
        spec_total: 58, typed: 54, serializable: 53, raw_unknown_only: 4
      )
    end

    it "writes the same report through rake coverage:records" do
      Rake.with_application do
        load File.join(root, "Rakefile")
        Dir.mktmpdir do |directory|
          Dir.chdir(directory) do
            Rake::Task["coverage:records"].invoke
            expect(JSON.parse(File.read("coverage.json"))).to eq(expected)
          end
        end
      end
    end
  end
end
