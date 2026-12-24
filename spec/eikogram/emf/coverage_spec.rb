# frozen_string_literal: true

require "spec_helper"
require "json"
require "open3"
require "tmpdir"

RSpec.describe Eikogram::Emf::Coverage do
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
    codes = Eikogram::Emf::Emr::Binary::TypeCodes.constants.map { |c| Eikogram::Emf::Emr::Binary::TypeCodes.const_get(c) }
    expect(codes).to eq(codes.uniq)
    expect(report[:emf][:records].map { |r| r[:code] }).to match_array(codes)
    expect(report[:emf][:totals][:total]).to eq(codes.size)
  end

  it "pins the MS-EMF, MS-WMF and MS-EMFPLUS totals to the specification tables" do
    emf_codes = (1..122).to_a - [69, 107, 117]
    expect(report[:emf][:records].map { |r| r[:code] }).to eq(emf_codes)
    expect(report[:emf][:totals][:total]).to eq(119)
    expect(report[:emf_plus][:records].map { |r| r[:code] }).to eq((0x4001..0x403A).to_a)
    expect(report[:emf_plus][:totals][:total]).to eq(58)
    expect(report[:wmf][:totals][:total]).to eq(70)
  end

  it "counts records with no payload beyond their framing as modeled" do
    %w[ABORTPATH BEGINPATH ENDPATH CLOSEFIGURE FLATTENPATH WIDENPATH SAVEDC SETMETARGN].each do |name|
      record = report[:emf][:records].find { |r| r[:name] == name }
      expect(record).to include(parsed: true, modeled: true, serialized: true, opaque: false), name
    end
  end

  it "counts META_EOF as modeled and serialized, since it has a model class and a serializer branch" do
    eof = report[:wmf][:records].find { |r| r[:name] == "META_EOF" }
    expect(eof).to include(parsed: true, modeled: true, serialized: true, opaque: false)
    expect(Eikogram::Emf::Model::Wmf::Records::Eof).to be_a(Class)
  end

  it "counts every WMF record as modeled except those the parser keeps verbatim" do
    totals = report[:wmf][:totals]
    expect(totals[:modeled] + totals[:opaque]).to eq(totals[:total])
    expect(report[:wmf][:records].reject { |r| r[:modeled] }.map { |r| r[:name] }).not_to include("META_EOF")
  end

  it "treats only a body-only class as untyped" do
    expect(described_class.send(:emf_typed?, Eikogram::Emf::Emr::Binary::Records::GlsRecord)).to be(false)
    expect(described_class.send(:emf_typed?, Eikogram::Emf::Emr::Binary::Records::AbortPath)).to be(true)
  end

  it "reports parsed uniformly: every record is retained by its reader" do
    report.each_value { |section| expect(section[:totals][:parsed]).to eq(section[:totals][:total]) }
  end

  it "covers every MS-WMF and MS-EMFPLUS record type of its tables" do
    expect(report[:wmf][:records].map { |r| r[:code] }).to match_array(described_class::WMF_TYPES.values)
    expect(report[:emf_plus][:records].map { |r| r[:code] }).to match_array(described_class::EMF_PLUS_TYPES.values)
    expect(described_class::WMF_TYPES.values).to eq(described_class::WMF_TYPES.values.uniq)
    expect(described_class::EMF_PLUS_TYPES.values).to eq(described_class::EMF_PLUS_TYPES.values.uniq)
  end

  it "knows every registered EMF+ class and every typed WMF function" do
    expect(Eikogram::Emf::EmfPlus::Records.registry.keys - described_class::EMF_PLUS_TYPES.values).to be_empty
    typed = report[:wmf][:records].select { |r| r[:modeled] }.map { |r| r[:code] & 0xFF }
    expect(Eikogram::Emf::Wmf::Binary::TYPED_FUNCTIONS - typed).to be_empty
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

  it "flags records the specification defines as opaque, with a reason" do
    flagged = ->(key) { report[key][:records].select { |r| r[:opaque_by_spec] }.map { |r| r[:name] } }
    expect(flagged.call(:emf)).to match_array(%w[GLSRECORD GLSBOUNDEDRECORD DRAWESCAPE EXTESCAPE NAMEDESCAPE])
    expect(flagged.call(:wmf)).to eq(%w[META_ESCAPE])
    expect(flagged.call(:emf_plus)).to be_empty
    report.each_value do |section|
      section[:records].each do |r|
        expect(r[:opaque_by_spec_reason].nil?).to eq(!r[:opaque_by_spec]), r[:name]
      end
      expect(section[:totals][:opaque_by_spec]).to eq(section[:records].count { |r| r[:opaque_by_spec] })
    end
  end

  it "keeps modeled + opaque equal to total alongside opaque_by_spec" do
    report.each_value do |section|
      t = section[:totals]
      expect(t[:modeled] + t[:opaque]).to eq(t[:total])
      expect(t[:opaque_by_spec]).to be <= t[:total]
    end
  end

  it "renders JSON and a markdown summary" do
    expect(JSON.parse(described_class.json_report).keys).to eq(%w[wmf emf emf_plus])
    expect(described_class.to_markdown).to include("| opaque_by_spec |").and(include("| emf_plus |"))
  end

  it "documents every emitted JSON field in the README coverage section" do
    readme = File.read(File.expand_path("../../../README.adoc", __dir__))
    section = readme[/^== Record coverage counters$.*?(?=^== )/m]
    fields = report.values.flat_map { |s| s[:totals].keys + s[:records].flat_map(&:keys) }.uniq
    expect(fields).to include(:opaque_by_spec, :opaque_by_spec_reason)
    fields.each { |field| expect(section).to include("`#{field}`"), "README does not document #{field}" }
  end
end

RSpec.describe Eikogram::Emf::Coverage::Counter do
  let(:counter) { described_class.new }
  let(:root) { File.expand_path("../../..", __dir__) }
  let(:wmf_paths) { %w[placeable-line standard-line].map { |name| "#{root}/spec/fixtures/wmf/#{name}.wmf" } }

  def row(format, code)
    counter.rows.find { |entry| entry.values_at("format", "type") == [format, code] }
  end

  def emf_bytes(*records)
    bytes = File.binread("#{root}/spec/fixtures/simple/image1.emf")
    header = bytes.byteslice(0, bytes.unpack1("V", offset: 4))
    body = records.join + [14, 20, 0, 0, 20].pack("V*")
    header[48, 8] = [header.bytesize + body.bytesize, records.size + 2].pack("V*")
    header + body
  end

  it "counts decoded and generic occurrences across two WMF fixtures, without counting their headers" do
    wmf_paths.each { |path| counter.add(Eikogram::Emf::Coverage.parse_file(path)) }
    seen = counter.rows.reject { |entry| entry.values_at("decoded", "generic") == [0, 0] }
    values = seen.map { |entry| entry.values_at("format", "type", "name", "decoded", "generic") }
    expect(values).to eq([
                           ["wmf", 0, "META_EOF", 2, 0],
                           ["wmf", 0x0213, "META_LINETO", 2, 0],
                           ["wmf", 0x0214, "META_MOVETO", 2, 0],
                           ["wmf", 0x7FFE, "UNKNOWN", 0, 2]
                         ])
  end

  it "emits unseen spec types in format and numeric order, excluding reserved gaps" do
    rows = counter.rows
    expect(rows.group_by { |entry| entry.fetch("format") }.transform_values(&:size)).to eq(
      "wmf" => 70, "emf" => 119, "emfplus" => 58
    )
    formats = %w[wmf emf emfplus]
    expect(rows).to eq(rows.sort_by { |entry| [formats.index(entry.fetch("format")), entry.fetch("type")] })
    expect(rows.map { |entry| entry.values_at("decoded", "generic") }.uniq).to eq([[0, 0]])
    expect(row("emf", 69)).to be_nil
    expect(row("emfplus", 0x4005).fetch("name")).to eq("EmfPlusMultiFormatStart")
  end

  it "counts EMF headers and EOFs, and distinguishes malformed known records from decoded ones" do
    valid = [27, 16, 1, 2].pack("V*")
    malformed = [27, 8].pack("V*")
    unknown = [0xFFFF, 8].pack("V*")
    counter.add(Eikogram::Emf::Emr::Parser.call(emf_bytes(valid, malformed, unknown)))
    expect(row("emf", 1).fetch("decoded")).to eq(1)
    expect(row("emf", 14).fetch("decoded")).to eq(1)
    expect(row("emf", 27).values_at("decoded", "generic")).to eq([1, 1])
    expect(row("emf", 0xFFFF).values_at("name", "decoded", "generic")).to eq(["UNKNOWN", 0, 1])
  end

  it "counts embedded EMF+ independently of its containing comment, including failed decodes" do
    payload = "EMF+".b + [0x4004, 0, 12, 0, 0x4009, 0, 12, 0, 0x4FFF, 0, 12, 0].pack("vvVV" * 3)
    comment = [70, 12 + payload.bytesize, payload.bytesize].pack("V*") + payload
    counter.add(Eikogram::Emf::Emr::Parser.call(emf_bytes(comment)))
    expect(row("emf", 70).fetch("decoded")).to eq(1)
    expect(row("emfplus", 0x4004).values_at("decoded", "generic")).to eq([1, 0])
    expect(row("emfplus", 0x4009).values_at("decoded", "generic")).to eq([0, 1])
    expect(row("emfplus", 0x4FFF).values_at("name", "decoded", "generic")).to eq(["UNKNOWN", 0, 1])
  end

  it "keeps alternate WMF high bytes separate and names them by the low byte, except EOF" do
    bytes = File.binread(wmf_paths.last)
    bytes[22, 2] = [0x0314].pack("v")
    counter.add(Eikogram::Emf::Wmf::Parser.call(bytes))
    expect(row("wmf", 0x0314).values_at("name", "decoded")).to eq(["META_MOVETO", 1])
    expect(row("wmf", 0x0214).fetch("decoded")).to eq(0)
  end

  it "writes the shared schema's required fields, types, enums and bounds" do
    wmf_paths.each { |path| counter.add(Eikogram::Emf::Coverage.parse_file(path)) }
    counter.add(Eikogram::Emf::Emr::Parser.call(emf_bytes([0xFFFF, 8].pack("V*"))))
    schema = JSON.parse(File.read("#{root}/docs/coverage-schema.json"))
    expect(schema.fetch("type")).to eq("array")
    item = schema.fetch("items")
    expect(item.fetch("additionalProperties")).to be(false)
    JSON.parse(counter.to_json).each do |entry|
      expect(entry.keys).to match_array(item.fetch("required"))
      item.fetch("properties").each do |key, rules|
        value = entry.fetch(key)
        expect(value).to be_a({ "string" => String, "integer" => Integer }.fetch(rules.fetch("type")))
        expect(rules.fetch("enum")).to include(value) if rules.key?("enum")
        expect(value).to be >= rules.fetch("minimum") if rules.key?("minimum")
        expect(value).to be <= rules.fetch("maximum") if rules.key?("maximum")
        expect(value.length).to be >= rules.fetch("minLength") if rules.key?("minLength")
      end
    end
  end

  it "lists the coverage task from the root Rakefile" do
    stdout, stderr, status = Open3.capture3("bundle", "exec", "rake", "-T", chdir: root)
    expect(status.success?).to be(true), stderr
    expect(stdout).to match(/^rake coverage:records\s+#/)
  end

  it "writes the Ruby coverage report through Rake even when the native backend is requested" do
    wmf_paths.each { |path| counter.add(Eikogram::Emf::Coverage.parse_file(path)) }
    Dir.mktmpdir do |dir|
      output = File.join(dir, "coverage.json")
      _stdout, stderr, status = Open3.capture3(
        { "CORPUS" => "#{root}/spec/fixtures/wmf", "OUTPUT" => output, "EMF_BACKEND" => "native",
          "EMF_NATIVE_LIBRARY" => File.join(dir, "unavailable-native-library") },
        "bundle", "exec", "rake", "coverage:records", chdir: root
      )
      expect(status.success?).to be(true), stderr
      expect(JSON.parse(File.read(output))).to eq(counter.rows)
    end
  end
end
