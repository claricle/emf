# frozen_string_literal: true

require "spec_helper"

RSpec.describe "EMF colour-management records" do
  r = Emf::Emr::Binary::Records
  tail = "\xDE\xAD\xBE\xEF".b
  endpoints = [100, -200, 300, 0x3FFF_FFFF, -0x4000_0000, 6, 7, 8, 9]
  logcolorspace = lambda do |filename|
    [0x5053_4F43, 0x400, 328 + (filename.bytesize - 260), 1, -4].pack("V3l<2") + endpoints.pack("l<9") +
      [0x10000, 0x20000, 0x30000].pack("V3") + filename
  end
  ansi_file = "C:\\srgb.icm\0".b.ljust(260, "\0".b)
  wide_file = "C:\\srgb.icm\0".encode(Encoding::UTF_16LE).b.ljust(520, "\0".b)
  ansi_name = "srgb\0".b
  wide_name = "sRGB\0".encode(Encoding::UTF_16LE).b
  profile = (1..9).to_a.pack("C*")
  lcs_fields = { lcs_signature: 0x5053_4F43, lcs_version: 0x400, color_space_type: 1, intent: -4, endpoints: endpoints,
                 gamma_red: 0x10000, gamma_green: 0x20000, gamma_blue: 0x30000 }

  # [class, type, body, field values, values of the derived readers]
  cases = [
    [r::CreateColorspace, 99, [5].pack("V") + logcolorspace.call(ansi_file),
     { ih_cs: 5, lcs_size: 328, **lcs_fields, filename_bytes: ansi_file }, { filename: "C:\\srgb.icm" }],
    [r::CreateColorspaceW, 122, [6].pack("V") + logcolorspace.call(wide_file) + [1, profile.bytesize].pack("V2") + profile,
     { ih_cs: 6, lcs_size: 588, **lcs_fields, filename_bytes: wide_file, dw_flags: 1, cb_data: 9, profile_bytes: profile },
     { filename: "C:\\srgb.icm" }],
    [r::SetColorspace, 100, [7].pack("V"), { ih_cs: 7 }, {}],
    [r::DeleteColorspace, 101, [0xFFFF_FFFF].pack("V"), { ih_cs: 0xFFFF_FFFF }, {}],
    [r::SetIcmProfileA, 112, [0x11, ansi_name.bytesize, profile.bytesize].pack("V3") + ansi_name + profile,
     { dw_flags: 0x11, cb_name: 5, cb_data: 9, name_bytes: ansi_name, profile_bytes: profile }, { profile_name: "srgb" }],
    [r::SetIcmProfileW, 113, [1, wide_name.bytesize, 0].pack("V3") + wide_name,
     { dw_flags: 1, cb_name: 10, cb_data: 0, name_bytes: wide_name, profile_bytes: "".b }, { profile_name: "sRGB" }],
    [r::ColorMatchToTargetW, 121, [2, 1, wide_name.bytesize, profile.bytesize].pack("V4") + wide_name + profile,
     { dw_action: 2, dw_flags: 1, cb_name: 10, cb_data: 9, name_bytes: wide_name, profile_bytes: profile },
     { profile_name: "sRGB" }],
    [r::ColorCorrectPalette, 111, [3, 1, 256, 0].pack("V4"),
     { ih_palette: 3, first_entry: 1, entry_count: 256, reserved: 0 }, {}]
  ]

  record = ->(type, body) { [type, 8 + body.bytesize].pack("V2") + body }

  it "reports every colour-management record as modeled and serialized, not opaque" do
    codes = cases.map { |entry| entry[1] }
    rows = Emf::Coverage.emf[:records].select { |row| codes.include?(row[:code]) }
    expect(rows.map { |row| row[:code] }).to match_array(codes)
    expect(rows).to all(include(modeled: true, serialized: true, opaque: false))
  end

  cases.each do |klass, type, body, fields, derived|
    describe klass.name.split("::").last do
      let(:bytes) { record.call(type, body) }

      it "decodes the typed fields" do
        wire = klass.read(bytes)
        fields.each { |name, value| expect(wire.public_send(name)).to eq(value), name.to_s }
        derived.each { |name, value| expect(wire.public_send(name)).to eq(value), name.to_s }
        expect(wire.trailing).to eq("".b)
        expect(wire.body).to eq(body)
      end

      it "round-trips the exact bytes, with bytes past the declared sizes kept verbatim" do
        expect(klass.read(bytes).to_binary_s).to eq(bytes)
        padded = record.call(type, body + tail)
        wire = klass.read(padded)
        expect(wire.trailing).to eq(tail)
        expect(wire.to_binary_s).to eq(padded)
      end

      it "serializes from the typed fields alone" do
        built = klass.new(i_type: type, n_size: bytes.bytesize, **fields)
        expect(built.to_binary_s).to eq(bytes)
      end

      it "survives Marshal, whole, padded and short" do
        [bytes, record.call(type, body + tail), record.call(type, body.byteslice(0, 3))].each do |input|
          copy = Marshal.load(Marshal.dump(klass.read(input)))
          expect(copy).to be_a(klass)
          expect(copy.to_binary_s).to eq(input)
          expect(copy.body).to eq(input.byteslice(8..))
        end
        expect(Marshal.load(Marshal.dump(klass.new(i_type: type, n_size: bytes.bytesize, **fields))).to_binary_s).to eq(bytes)
      end

      it "keeps a body too short for its fields as trailing bytes of the same class" do
        short = record.call(type, body.byteslice(0, 3))
        wire = Emf::Emr::Parser.call("#{Emf::Emr::Binary::Header.new(i_type: 1, n_size: 108,
                                                                     d_signature: 0x464D4520).to_binary_s}#{short}").records.first.wire
        expect(wire).to be_a(klass)
        expect(wire.trailing).to eq(body.byteslice(0, 3))
        expect { wire.public_send(fields.keys.first) }.to raise_error(ArgumentError)
        expect(wire.to_binary_s).to eq(short)
      end
    end
  end

  it "stops typing at a count that overruns the record and keeps the rest verbatim" do
    body = [0x11, 0xFFFF, profile.bytesize].pack("V3") + ansi_name
    wire = r::SetIcmProfileA.read(record.call(112, body))
    expect([wire.dw_flags, wire.cb_name, wire.cb_data]).to eq([0x11, 0xFFFF, 9])
    expect { wire.name_bytes }.to raise_error(ArgumentError)
    expect { wire.profile_bytes }.to raise_error(ArgumentError)
    expect(wire.trailing).to eq(ansi_name)
    expect(wire.to_binary_s).to eq(record.call(112, body))
  end

  it "reads a zero-length profile name as an empty name, ANSI or wide, with or without profile data" do
    [[r::SetIcmProfileA, 112, [0x11, 0, 0].pack("V3")],
     [r::SetIcmProfileA, 112, [0x11, 0, 3].pack("V3") + "abc".b],
     [r::SetIcmProfileW, 113, [1, 0, 0].pack("V3")],
     [r::ColorMatchToTargetW, 121, [2, 1, 0, 0].pack("V4")]].each do |klass, type, body|
      name = klass.read(record.call(type, body)).profile_name
      expect(name).to eq(""), klass.name
      expect(name.encoding).to eq(Encoding::UTF_8), klass.name
    end
  end

  it "re-reads the typed fields when the body is assigned" do
    wire = r::ColorMatchToTargetW.new(i_type: 121, n_size: 8, body: "".b)
    expect { wire.dw_action }.to raise_error(ArgumentError)
    body = cases.find { |entry| entry[1] == 121 }[2]
    wire.body = body
    expect([wire.dw_action, wire.name_bytes]).to eq([2, wide_name])
  end

  it "edits a field in place and checks the value before changing any byte" do
    bytes = record.call(122, cases.find { |entry| entry[1] == 122 }[2])
    wire = r::CreateColorspaceW.read(bytes)
    wire.gamma_green = 0xFFFF_FFFF
    wire.endpoints_bytes = "\1".b * 36
    expected = bytes.dup
    expected[12 + 60, 4] = [0xFFFF_FFFF].pack("V")
    expected[12 + 20, 36] = "\1".b * 36
    expect(wire.to_binary_s).to eq(expected)
    expect { wire.intent = 0x8000_0000 }.to raise_error(RangeError)
    expect { wire.profile_bytes = "short" }.to raise_error(ArgumentError)
    expect { wire.endpoints = [1] }.to raise_error(ArgumentError)
    expect(wire).not_to respond_to(:cb_data=)
    expect(wire.to_binary_s).to eq(expected)
  end
end
