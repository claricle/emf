# frozen_string_literal: true

require "emf/native/record_library"

RSpec.describe "native tree comparison inventory" do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:report) { File.read(File.join(root, "docs/native-tree-comparison.md")) }

  def table_rows(heading)
    report.split("## #{heading}\n", 2).last.split("\n## ", 2).first.lines.filter_map do |line|
      columns = line.strip.split("|").map(&:strip)
      columns[1..] if columns[2] == "Yes" || columns[3] == "Yes"
    end
  end

  def exports_for(column)
    table_rows("Every exported emf-ffi symbol family").flat_map do |row|
      row[column] == "Yes" ? row.first.scan(/`(emf_\w+)`/).flatten : []
    end
  end

  it "accounts for every gem crate, including the isolated fuzz package" do
    manifests = Dir.glob(File.join(root, "emf-rs/{crates/*,fuzz}/Cargo.toml"))
    packages = manifests.map { |path| File.read(path).match(/^name = "([^"]+)"/)[1] }
    listed = table_rows("Every crate").filter_map { |row| row.first.delete("`") if row[1] == "Yes" }

    expect(listed).to match_array(packages)
  end

  it "accounts for every unmangled gem FFI export exactly once" do
    sources = Dir.glob(File.join(root, "emf-rs/crates/emf-ffi/src/**/*.rs"))
    exports = sources.flat_map do |path|
      File.read(path).scan(/#\[no_mangle\]\s*pub\s+(?:unsafe\s+)?extern "C" fn (\w+)/).flatten
    end

    expect(exports).not_to be_empty
    expect(exports_for(1)).to match_array(exports)
  end

  it "accounts for every upstream record ABI entry bound by the gem exactly once" do
    expect(exports_for(2)).to match_array(Emf::Native::RecordLibrary::SIGNATURES.keys.map(&:to_s))
  end

  it "identifies all shared symbol names as collisions or distinct handle ownership" do
    shared = exports_for(1) & exports_for(2)
    rows = table_rows("Every exported emf-ffi symbol family")

    shared.each do |symbol|
      row = rows.find { |entry| entry.first.include?("`#{symbol}`") }
      expect(row.last).to match(/Collision:|different opaque document layouts/)
    end
  end
end
