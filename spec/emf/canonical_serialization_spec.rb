# frozen_string_literal: true

require "spec_helper"
require_relative "../support/native_library_context"

RSpec.describe "Canonical EMF serialization" do
  let(:fixture_root) { Emf::SpecSupport::FixturePath.fixtures_root }
  let(:records) { Emf::Emr::Binary::Records }
  let(:adapter) { Emf::Model::Emr::Records::WireAdapter }

  # These deliberately corrupted fixtures do not parse into a metafile.
  unreadable = %w[bad_corrupted_2014-12-02-215338.emf bad_corrupted_2014-12-02-215428.emf]
  Dir.glob(Emf::SpecSupport::FixturePath.fixture("**", "*.emf")).each do |path|
    if unreadable.include?(File.basename(path))
      it "cannot canonicalize #{File.basename(path)} because parsing rejects it" do
        expect { Emf.parse_file(path) }.to raise_error(Emf::FormatError)
      end
    else
      it "is idempotent for #{File.basename(path)}" do
        canonical = Emf.serialize(Emf.parse_file(path), canonical: true)
        expect(Emf.serialize(Emf.parse(canonical), canonical: true)).to eq(canonical)
      end
    end
  end

  def build_metafile(slack:, padding:, description: nil, fixed_size: 108, **header_fields)
    bounds = Emf::Model::Geometry::Rect.new(left: 0, top: 0, right: 0, bottom: 0)
    size = Emf::Model::Geometry::Size.new(cx: 0, cy: 0)
    header = Emf::Model::Emr::Header.new(
      bounds: bounds, frame: bounds, signature: 0x464d4520, version: 0x10000,
      n_bytes: slack, n_records: slack, n_handles: slack, s_reserved: slack,
      n_description: 0, off_description: slack, n_pal_entries: 0, device_pixels: size,
      device_mm: size, cb_pixel_format: 0, off_pixel_format: 0, b_open_gl: 0,
      szl_micrometers: size, n_size: fixed_size, description: description, **header_fields
    )
    entries = [
      adapter.build(records::SelectObject, i_type: 37, ih_object: 3),
      adapter.build(records::SelectObject, i_type: 37, ih_object: 0x8000000f),
      adapter.build(records::Comment, i_type: 70, cb_data: 1, data: "x#{padding}"),
      adapter.build(records::Eof, i_type: 14, off_pal_entries: 16, n_size_last: 20)
    ]
    Emf::Model::Metafile.new(format: :emf, header: header, records: entries, trailing: "tail")
  end

  it "writes the same golden bytes despite different header bookkeeping, reserved fields and comment padding" do
    first = build_metafile(slack: 0, padding: "\0" * 3)
    second = build_metafile(slack: 41, padding: "\xff".b * 3)
    header = [1, 108, *Array.new(8, 0), 0x464d4520, 0x10000, 172, 5, 4, *Array.new(12, 0)].pack("V*")
    body = "#{[37, 12, 3, 37, 12, 0x8000000f, 70, 16, 1].pack('V*')}x\0\0\0#{[14, 20, 0, 16, 20].pack('V*')}tail"
    expect(Emf.serialize(first, canonical: true)).to eq(header + body)
    expect(Emf.serialize(second, canonical: true)).to eq(header + body)
    expect(Emf.serialize(second)).not_to eq(header + body)
  end

  it "encodes an explicit description after the fixed header with exactly one terminating NUL" do
    metafile = build_metafile(slack: 0, padding: "\0" * 3, description: "a\0b\0\0")
    canonical = Emf.serialize(metafile, canonical: true)
    expect(canonical.unpack("V2", offset: 60)).to eq([4, 108])
    expect(canonical.byteslice(108, 8)).to eq([97, 0, 98, 0].pack("v*"))
    expect(Emf.serialize(Emf.parse(canonical), canonical: true)).to eq(canonical)
  end

  it "documents the explicit description and opaque header error beside the description rule" do
    document = File.read(File.expand_path("../../docs/canonical-serialization.adoc", __dir__))
    description_rule = document.split("|`nDescription`, `offDescription`", 2).last.split("|Target", 2).first

    expect(description_rule).to match(/explicit description.*opaque.*Header#trailing.*raises.*SerializeError/m)
  end

  it "rejects an explicit description combined with opaque header trailing bytes" do
    metafile = build_metafile(slack: 0, padding: "\0" * 3, description: "title", trailing: "opaque".b)

    expect { Emf.serialize(metafile, canonical: true) }.to raise_error(Emf::SerializeError, /opaque header bytes/)
  end

  shared_examples "canonical text padding" do
    %w[EA-test-file-001.emf EA-test-file-002.emf].each do |fixture|
      it "zeroes internal EXTTEXTOUTW alignment padding in #{fixture}" do
        original = File.binread(File.join(fixture_root, "emf-ea", fixture))
        parsed = Emf.parse(original)
        index = parsed.records.index do |record|
          record.type_id.to_i == 84 && record.wire.n_chars.to_i == 51 && record.wire.off_string.to_i == 76
        end
        expect(index).not_to be_nil
        record = parsed.records.fetch(index)
        expect(record.wire.off_dx.to_i).to eq(180)
        changed = original.dup
        changed[record.offset + 178, 2] = "\xab\xcd".b
        changed_model = Emf.parse(changed)
        before = changed_model.records.fetch(index).to_binary_s

        canonical = Emf.serialize(changed_model, canonical: true)
        expect(canonical).to eq(Emf.serialize(parsed, canonical: true))
        output_record = Emf.parse(canonical).records.fetch(index)
        expect(output_record.to_binary_s.byteslice(178, 2)).to eq("\0\0".b)
        expect(output_record.wire.string_bytes).to eq(record.wire.string_bytes)
        expect(output_record.wire.dx).to eq(record.wire.dx)
        expect(Emf.serialize(Emf.parse(canonical), canonical: true)).to eq(canonical)
        expect(changed_model.records.fetch(index).to_binary_s).to eq(before)
        expect(Emf.serialize(changed_model)).to eq(changed)
      end
    end
  end

  [0, 0x100, 0x2000, 0x2100].each do |options|
    it "normalizes EXTTEXTOUTW padding with options #{options} without changing text or Dx data" do
      built = build_metafile(slack: 0, padding: "\0" * 3)
      fixed_size = options.anybits?(0x100) ? 60 : 76
      dx = options.anybits?(0x2000) ? [7, 11] : [7]
      text = adapter.build(records::ExtTextOutW, i_type: 84, n_chars: 1, off_string: fixed_size,
                                                 f_options: options, off_dx: fixed_size + 4,
                                                 trailing: "x\0\xab\xcd".b + dx.pack("V*"))
      metafile = Emf::Model::Metafile.new(format: :emf, header: built.header, records: [text, built.records.last])
      canonical = Emf.parse(Emf.serialize(metafile, canonical: true)).records.first

      expect(canonical.to_binary_s).to eq(text.to_binary_s.sub("\xab\xcd".b, "\0\0".b))
      expect(canonical.wire.string_bytes).to eq("x\0".b)
      expect(canonical.wire.dx).to eq(dx)
    end
  end

  it "preserves opaque EXTTEXTOUTW gaps larger than alignment padding" do
    built = build_metafile(slack: 0, padding: "\0" * 3)
    text = adapter.build(records::ExtTextOutW, i_type: 84, n_chars: 1, off_string: 76, off_dx: 84,
                                               trailing: "x\0opaque".b + [7].pack("V"))
    metafile = Emf::Model::Metafile.new(format: :emf, header: built.header, records: [text, built.records.last])

    expect(Emf.parse(Emf.serialize(metafile, canonical: true)).records.first.to_binary_s).to eq(text.to_binary_s)
  end

  it "preserves the built header layout when description bookkeeping points into its extensions" do
    built = build_metafile(slack: 0, padding: "\0" * 3, n_description: 2, off_description: 100)
    metafile = Emf::Model::Metafile.new(format: :emf, header: built.header, records: [built.records.last])

    expect(metafile.header.record_bytes.bytesize).to eq(108)
    bytes = Emf.serialize(metafile)
    expect(bytes.bytesize).to eq(128)
    expect(Emf.parse(bytes).records.map { |record| record.type_id.to_i }).to eq([14])
  end

  it "uses the built header layout instead of stale bookkeeping for an explicit description" do
    micrometers = Emf::Model::Geometry::Size.new(cx: 7, cy: 9)
    options = { slack: 0, padding: "\0" * 3, description: "x", szl_micrometers: micrometers }
    first = Emf.serialize(build_metafile(**options), canonical: true)
    stale = build_metafile(**options, n_description: 1, off_description: 88)

    expect(Emf.serialize(stale, canonical: true)).to eq(first)
    expect(first.unpack1("V", offset: 4)).to eq(112)
    expect(first.unpack("l<2", offset: 100)).to eq([7, 9])
    expect(first.unpack1("V", offset: 64)).to eq(108)
  end

  { "binary bytes" => "\xff\xfe".b, "invalid UTF-8" => "a\xffb" }.each do |label, description|
    it "raises SerializeError for an explicit description containing #{label}" do
      metafile = build_metafile(slack: 0, padding: "\0" * 3, description: description)

      expect { Emf.serialize(metafile, canonical: true) }.to raise_error(Emf::SerializeError, /description/)
    end
  end

  def with_backend(settings)
    previous = settings.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    ENV.update(settings)
    yield
  ensure
    ENV.update(previous)
  end

  shared_examples "canonical short headers" do |backend|
    it "keeps the 108-byte layout without a description when the pixel format overlaps micrometers" do
      expect(Emf.backend).to eq(backend)
      header = [1, 108, *Array.new(8, 0), 0x464d4520, 0x10000, 128, 2, 1,
                *Array.new(7, 0), 8, 100, 0, 11, 12].pack("V*")
      bytes = header + [14, 20, 0, 16, 20].pack("V*")
      parsed = Emf.parse(bytes)
      model = parsed.header

      expect([model.cb_pixel_format.to_i, model.off_pixel_format.to_i, model.szl_micrometers.cx,
              model.szl_micrometers.cy, model.trailing.bytesize]).to eq([8, 100, 11, 12, 0])
      expect(Emf.serialize(parsed)).to eq(bytes)
    end

    [[88, "A", 92], [88, "AB", 96], [100, "A", 104]].each do |fixed_size, description, total_size|
      it "round-trips an explicit description in a #{total_size}-byte header" do
        expect(Emf.backend).to eq(backend)
        metafile = build_metafile(slack: 0, padding: "\0" * 3, description: description, fixed_size: fixed_size)
        bytes = Emf.serialize(metafile, canonical: true)
        parsed = Emf.parse(bytes)
        header = parsed.header

        expect(header.n_size).to eq(total_size)
        expect(header.off_description).to eq(fixed_size)
        expect(header.trailing).to eq(bytes.byteslice(fixed_size, total_size - fixed_size))
        expect(header.description_bytes).to eq("#{description}\0".encode(Encoding::UTF_16LE).b)
        expect([header.cb_pixel_format, header.off_pixel_format, header.b_open_gl].map(&:to_i)).to eq([0, 0, 0])
        expect(header.pixel_format_bytes).to be_nil
        expect(Emf.serialize(parsed, canonical: true)).to eq(bytes)
      end
    end
  end

  context "with the Ruby backend" do
    around { |example| with_backend("EMF_BACKEND" => "ruby") { example.run } }

    include_examples "canonical short headers", :ruby
    include_examples "canonical text padding"
  end

  context "with the native snapshot backend" do
    include_context "with native library"

    around do |example|
      with_backend("EMF_BACKEND" => "native", "EMF_NATIVE_LIBRARY" => library) { example.run }
    end

    before do
      expect(Emf::Native.backend).to be_a(Emf::Native::Adapter)
    end

    include_examples "canonical short headers", :native
    include_examples "canonical text padding"
  end

  it "preserves a parsed description with an embedded NUL and double terminator" do
    metafile = Emf.parse_file(File.join(fixture_root, "emf", "test-007.emf"))
    canonical = Emf.parse(Emf.serialize(metafile, canonical: true))
    expected = "Metafile Companion\0Meteo1.emf\0\0".encode(Encoding::UTF_16LE).b
    expect(canonical.header.description_bytes).to eq(expected)
    expect(canonical.header.off_description).to eq(88)
  end

  it "reframes valid EMF+ comments in place and preserves malformed ones and raw records" do
    header = build_metafile(slack: 0, padding: "\0" * 3).header
    frame = "#{[0x4001, 0, 16, 1].pack('vvVV')}a\0\0\0"
    data = "EMF+#{frame}"
    entries = [
      adapter.build(records::Comment, i_type: 70, cb_data: data.bytesize, data: "#{data}junk"),
      adapter.build(records::Comment, i_type: 70, cb_data: 5, data: "EMF+oops"),
      adapter.build(records::Raw, i_type: 0xffff, payload: "raw!"),
      adapter.build(records::Comment, i_type: 70, cb_data: data.bytesize, data: data),
      adapter.build(records::Eof, i_type: 14, off_pal_entries: 16, n_size_last: 20)
    ]
    metafile = Emf::Model::Metafile.new(format: :emf_plus, header: header, records: entries)
    parsed = Emf.parse(Emf.serialize(metafile, canonical: true))
    expect(parsed.records.map(&:to_binary_s)).to eq([
                                                      [70, 32, 20].pack("V*") + data, *entries.drop(1).map(&:to_binary_s)
                                                    ])
  end
end
