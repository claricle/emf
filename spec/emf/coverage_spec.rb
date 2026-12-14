# frozen_string_literal: true

require "spec_helper"
require "emf/coverage"
require "net/http"
require "open3"
require "tmpdir"

RSpec.describe Emf::Coverage::Counter do
  let(:counter) { described_class.new }
  let(:root) { File.expand_path("../..", __dir__) }
  let(:wmf_paths) { %w[placeable-line standard-line].map { |name| "#{root}/spec/fixtures/wmf/#{name}.wmf" } }

  def row(format, code)
    counter.rows.find { |entry| entry.values_at("format", "type") == [format, code] }
  end

  def shared_schema
    uri = URI("https://raw.githubusercontent.com/claricle/emf-rs/0e2201fbd76eed6a88f2f1c9f89feceba989f5e9/docs/coverage-schema.json")
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 5) do |http|
      http.get(uri.request_uri)
    end
    response.value
    JSON.parse(response.body)
  end

  def emf_bytes(*records)
    bytes = File.binread("#{root}/spec/fixtures/simple/image1.emf")
    header = bytes.byteslice(0, bytes.unpack1("V", offset: 4))
    body = records.join + [14, 20, 0, 0, 20].pack("V*")
    header[48, 8] = [header.bytesize + body.bytesize, records.size + 2].pack("V*")
    header + body
  end

  it "counts decoded and generic occurrences across two WMF fixtures, without counting their headers" do
    wmf_paths.each { |path| counter.add(Emf::Coverage.parse_file(path)) }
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
    counter.add(Emf::Emr::Parser.call(emf_bytes(valid, malformed, unknown)))
    expect(row("emf", 1).fetch("decoded")).to eq(1)
    expect(row("emf", 14).fetch("decoded")).to eq(1)
    expect(row("emf", 27).values_at("decoded", "generic")).to eq([1, 1])
    expect(row("emf", 0xFFFF).values_at("name", "decoded", "generic")).to eq(["UNKNOWN", 0, 1])
  end

  it "counts embedded EMF+ independently of its containing comment, including failed decodes" do
    payload = "EMF+".b + [0x4004, 0, 12, 0, 0x4009, 0, 12, 0, 0x4FFF, 0, 12, 0].pack("vvVV" * 3)
    comment = [70, 12 + payload.bytesize, payload.bytesize].pack("V*") + payload
    counter.add(Emf::Emr::Parser.call(emf_bytes(comment)))
    expect(row("emf", 70).fetch("decoded")).to eq(1)
    expect(row("emfplus", 0x4004).values_at("decoded", "generic")).to eq([1, 0])
    expect(row("emfplus", 0x4009).values_at("decoded", "generic")).to eq([0, 1])
    expect(row("emfplus", 0x4FFF).values_at("name", "decoded", "generic")).to eq(["UNKNOWN", 0, 1])
  end

  it "keeps alternate WMF high bytes separate and names them by the low byte, except EOF" do
    bytes = File.binread(wmf_paths.last)
    bytes[22, 2] = [0x0314].pack("v")
    counter.add(Emf::Wmf::Parser.call(bytes))
    expect(row("wmf", 0x0314).values_at("name", "decoded")).to eq(["META_MOVETO", 1])
    expect(row("wmf", 0x0214).fetch("decoded")).to eq(0)
  end

  it "writes the shared schema's required fields, types, enums and bounds" do
    wmf_paths.each { |path| counter.add(Emf::Coverage.parse_file(path)) }
    counter.add(Emf::Emr::Parser.call(emf_bytes([0xFFFF, 8].pack("V*"))))
    schema = shared_schema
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

  it "runs the explicitly loaded rake task on the two fixtures with the requested Ruby backend" do
    wmf_paths.each { |path| counter.add(Emf::Coverage.parse_file(path)) }
    Dir.mktmpdir do |dir|
      output = File.join(dir, "coverage.json")
      _stdout, stderr, status = Open3.capture3(
        { "CORPUS" => "#{root}/spec/fixtures/wmf", "OUTPUT" => output, "EMF_BACKEND" => "ruby" },
        "bundle", "exec", "rake", "-f", "./lib/tasks/coverage.rake", "coverage:records", chdir: root
      )
      expect(status.success?).to be(true), stderr
      expect(JSON.parse(File.read(output))).to eq(counter.rows)
    end
  end
end
