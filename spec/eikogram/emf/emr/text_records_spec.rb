# frozen_string_literal: true

require "spec_helper"

RSpec.describe "EMF text and font-mapping records" do
  let(:records) { Eikogram::Emf::Emr::Binary::Records }
  let(:eof) { [14, 20, 0, 0, 20].pack("V5") }
  let(:metafile_header) { Eikogram::Emf::Emr::Binary::Header.new(i_type: 1, n_size: 108, d_signature: 0x464D4520).to_binary_s }
  let(:bounds) { [-5, -6, 70, 80].pack("l<4") }
  let(:rect) { [1, -2, 300, 400].pack("l<4") }
  let(:tail) { "tail\xA5".b }
  # U+1F600 as a surrogate pair, then a lone high surrogate.
  let(:surrogates) { "\x3D\xD8\x00\xDE\x00\xD8".b }

  def record(type, body)
    [type, 8 + body.bytesize].pack("V2") + body
  end

  # Parse the record inside a metafile and write it back.
  def round_trip(bytes)
    input = metafile_header + bytes + eof
    parsed = Eikogram::Emf::Emr::Parser.call(input)
    [parsed.records.first.wire, Eikogram::Emf::Emr::Serializer.call(parsed) == input]
  end

  # Two EmrText entries: the first with a rectangle and a Dx array, the second
  # under ETO_NO_RECT with no spacing. Offsets are from the record start.
  def poly_text(type, first, second)
    table_end = 40 + 40 + 24
    off_first = table_end
    off_dx = off_first + first.bytesize + ((4 - (first.bytesize % 4)) % 4)
    off_second = off_dx + 8
    width = type == 96 ? 1 : 2
    descriptors = [3, 4, first.bytesize / width, off_first, 0].pack("l<2V3") + rect + [off_dx].pack("V") +
                  [5, 6, second.bytesize / width, off_second, 0x100, 0].pack("l<2V4")
    payload = first + ("\0".b * (off_dx - off_first - first.bytesize)) + [7, 8].pack("V2") + second
    body = bounds + [2, 1.25, -0.5, 2].pack("VeeV") + descriptors + payload
    record(type, body + tail)
  end

  describe "coverage" do
    it "reports all five records modeled, not opaque" do
      emf = Eikogram::Emf::Coverage.emf[:records].to_h { |entry| [entry[:name], entry] }
      %w[SMALLTEXTOUT POLYTEXTOUTA POLYTEXTOUTW SETLINKEDUFIS FORCEUFIMAPPING].each do |name|
        expect(emf.fetch(name)).to include(modeled: true, serialized: true, opaque: false), name
      end
    end
  end

  describe "PolyTextOutW" do
    let(:bytes) { poly_text(97, "A\0B\0".b, surrogates) }

    it "types the header and the EmrText array and decodes each string through Utf16" do
      wire = records::PolyTextOutW.read(bytes)

      expect(wire.bounds).to eq(bounds)
      expect([wire.i_graphics_mode, wire.ex_scale, wire.ey_scale, wire.c_strings]).to eq([2, 1.25, -0.5, 2])
      first, second = wire.a_emr_text
      expect(first).to include(ptl_reference: { x: 3, y: 4 }, n_chars: 2, off_string: 104, options: 0,
                               rcl: { left: 1, top: -2, right: 300, bottom: 400 })
      expect(second).to include(n_chars: 3, options: 0x100, off_dx: 0)
      expect(second).not_to have_key(:rcl)
      expect(wire.text(0)).to eq("AB")
      expect(wire.text(1)).to eq("\u{1F600}�")
      expect(wire.dx_bytes(0)).to eq([7, 8].pack("V2"))
      expect(wire.entry_bounds(0)).to eq(rect)
      expect(wire.entry_bounds(1)).to be_nil
    end

    it "reports bad surrogates as diagnostics with offsets inside the string" do
      wire = records::PolyTextOutW.read(bytes)

      expect(wire.text_diagnostics(0)).to be_empty
      expect(wire.text_diagnostics(1).map(&:to_h)).to eq([{ code: :unpaired_surrogate, byte_offset: 4 }])
      expect { wire.text_diagnostics(2) }.to raise_error(ArgumentError)
    end

    it "writes back the exact bytes, before and after a string edit" do
      wire, same = round_trip(bytes)
      expect(same).to be(true)
      expect(wire.trailing.to_s).to end_with(tail)

      wire.set_text_bytes(1, "x\0y\0z\0".b)
      expect(wire.text(1)).to eq("xyz")
      expect(wire.text_diagnostics(1)).to be_empty
      expect(wire.to_binary_s).to eq(bytes.sub(surrogates, "x\0y\0z\0".b))
    end

    it "keeps a body too short for its descriptors as trailing bytes of the same class" do
      short = bytes.byteslice(0, 60)
      short[4, 4] = [60].pack("V")
      wire, same = round_trip(short)

      expect(wire).to be_a(records::PolyTextOutW)
      expect(same).to be(true)
      expect(wire.c_strings).to eq(2)
      expect { wire.a_emr_text }.to raise_error(ArgumentError)
      expect(wire.trailing.to_s).to eq(short.byteslice(40..))
      expect(wire.body).to eq(short.byteslice(8..))
    end

    it "survives Marshal" do
      copy = Marshal.load(Marshal.dump(records::PolyTextOutW.read(bytes)))
      expect(copy.to_binary_s).to eq(bytes)
      expect(copy.text(1)).to eq("\u{1F600}�")
    end

    # Each string read once walked the whole descriptor table and wrote the
    # whole record out, so listing a record's strings grew with their square.
    it "reads every string of a many-string record without rewalking the table or rewriting the record" do
      count = 200
      table_end = 40 + (24 * count)
      descriptors = Array.new(count) { |index| [0, 0, 1, table_end + (4 * index), 0x100, 0].pack("l<2V4") }.join
      strings = Array.new(count) { |index| [0x41 + (index % 26), 0].pack("v2") }.join
      wire = records::PolyTextOutW.read(record(97, bounds + [1, 1.0, 1.0, count].pack("VeeV") + descriptors + strings))
      allow(wire).to receive(:a_emr_text).and_call_original
      allow(wire).to receive(:to_binary_s).and_call_original
      allow(wire).to receive(:num_bytes).and_call_original

      texts = Array.new(count) { |index| wire.text(index) }
      count.times { |index| wire.text_diagnostics(index) }

      expect(texts.join).to eq((("A".."Z").to_a.join * 7) + ("A".."R").to_a.join)
      expect(wire).to have_received(:a_emr_text).at_most(:once)
      expect(wire).not_to have_received(:to_binary_s)
      expect(wire).not_to have_received(:num_bytes)
    end

    it "reads the strings of the new descriptors after the body is replaced" do
      wire = records::PolyTextOutW.read(bytes)
      expect(wire.text(1)).to eq("\u{1F600}�")

      wire.body = poly_text(97, "C\0".b, "x\0y\0".b).byteslice(8..)
      expect([wire.text(0), wire.text(1)]).to eq(%w[C xy])
      expect(wire.entry_bounds(0)).to eq(rect)
    end
  end

  describe "PolyTextOutA" do
    let(:bytes) { poly_text(96, "Caf\xE9".b, "\x80".b) }

    it "decodes 8-bit strings as Windows-1252 with no UTF-16 diagnostics and round-trips" do
      wire, same = round_trip(bytes)

      expect(same).to be(true)
      expect(wire.text(0)).to eq("Café")
      expect(wire.text(1)).to eq("€")
      expect(wire.text_diagnostics(1)).to eq([])
      expect(wire.a_emr_text.map { |entry| entry[:n_chars] }).to eq([4, 1])
    end
  end

  describe "SmallTextOut" do
    def small(options, text, chars: nil)
      width = options.anybits?(0x200) ? 1 : 2
      prefix = [-12, 25, chars || (text.bytesize / width), options, 2].pack("l<2V3") + [1.0, -2.0].pack("e2")
      record(108, prefix + (options.anybits?(0x100) ? "".b : bounds) + text + tail)
    end

    it "types bounds and 16-bit text, decoding through Utf16 with diagnostics" do
      wire, same = round_trip(small(0, surrogates))

      expect(same).to be(true)
      expect(wire.bounds).to eq(bounds)
      expect(wire.text).to eq("\u{1F600}�")
      expect(wire.text_diagnostics.map(&:to_h)).to eq([{ code: :unpaired_surrogate, byte_offset: 4 }])
      expect(wire.trailing.to_s).to eq(tail)
    end

    it "reads 8-bit text under ETO_SMALL_CHARS and no bounds under ETO_NO_RECT" do
      wire, same = round_trip(small(0x300, "Caf\xE9".b))

      expect(same).to be(true)
      expect(wire.bounds).to be_nil
      expect(wire.text).to eq("Café")
      expect(wire.text_diagnostics).to eq([])
    end

    it "keeps text longer than the record in trailing, with the same class and bytes" do
      bytes = small(0, "A\0".b, chars: 50)
      wire, same = round_trip(bytes)

      expect(wire).to be_a(records::SmallTextOut)
      expect(same).to be(true)
      expect(wire.bounds).to eq(bounds)
      expect { wire.text }.to raise_error(ArgumentError)
      expect(wire.body).to eq(bytes.byteslice(36..))
    end

    it "keeps the bounds bytes when fu_options gains ETO_NO_RECT after parsing" do
      bytes = small(0, "A\0B\0".b)
      input = metafile_header + bytes + eof
      parsed = Eikogram::Emf::Emr::Parser.call(input)
      parsed.records.first.wire.fu_options = 0x100
      output = Eikogram::Emf::Emr::Serializer.call(parsed)

      expected = bytes.dup
      expected[20, 4] = [0x100].pack("V")
      expect(output).to eq(metafile_header + expected + eof)
      expect(Eikogram::Emf::Emr::Parser.call(output).records.map { |r| r.wire.class })
        .to eq([records::SmallTextOut, records::Eof])
    end

    it "keeps the record bytes when c_chars grows after reading, and reports the text as truncated" do
      bytes = small(0, "A\0B\0".b)
      wire = records::SmallTextOut.read(bytes)
      wire.c_chars = 10

      expected = bytes.dup
      expected[16, 4] = [10].pack("V")
      expect(wire.to_binary_s).to eq(expected)
      expect { wire.text_bytes }.to raise_error(ArgumentError, /truncated/)
    end

    it "reads and writes the text at the current c_chars, the same as after re-parsing" do
      bytes = small(0x100, "a\0b\0".b)
      input = metafile_header + bytes + eof
      parsed = Eikogram::Emf::Emr::Parser.call(input)
      wire = parsed.records.first.wire
      wire.c_chars = 1

      expect(wire.text_bytes).to eq("a\0".b)
      expect(wire.text).to eq("a")
      reparsed = Eikogram::Emf::Emr::Parser.call(Eikogram::Emf::Emr::Serializer.call(parsed)).records.first.wire
      expect(reparsed.text).to eq(wire.text)

      wire.text_bytes = "z\0".b
      expect(wire.text).to eq("z")
      expect(wire.to_binary_s).to eq(bytes.sub("a\0b\0".b, "z\0b\0".b).tap { |b| b[16, 4] = [1].pack("V") })
      expect { wire.text_bytes = "z\0y\0".b }.to raise_error(ArgumentError, /2 bytes/)
    end

    it "reads and writes the bounds when ETO_NO_RECT is cleared after reading, the same as after re-parsing" do
      bytes = small(0x100, bounds + "A\0B\0".b, chars: 2)
      wire = records::SmallTextOut.read(bytes)
      wire.fu_options = 0

      expect(wire.bounds).to eq(bounds)
      expect(wire.text_bytes).to eq("A\0B\0".b)
      expect(records::SmallTextOut.read(wire.to_binary_s).bounds).to eq(wire.bounds)

      wire.bounds = "x" * 16
      expect(wire.bounds).to eq("x" * 16)
      expected = bytes.sub(bounds, "x" * 16).tap { |b| b[20, 4] = [0].pack("V") }
      expect(wire.to_binary_s).to eq(expected)
    end

    it "builds from field values" do
      built = records::SmallTextOut.new(i_type: 108, n_size: 61, x_dest: -12, y_dest: 25, c_chars: 2, fu_options: 0,
                                        i_graphics_mode: 2, ex_scale: 1.0, ey_scale: -2.0, bounds: bounds,
                                        text_bytes: "A\0B\0".b, trailing: tail)
      expect(built.to_binary_s).to eq(small(0, "A\0B\0".b))
      expect(built.text).to eq("AB")
    end
  end

  describe "SetLinkedUfis" do
    let(:first) { [0x8000_0001, 0xFFFF_FFFF].pack("V2") }
    let(:second) { [0x1234_5678, 7].pack("V2") }
    let(:bytes) { record(119, [2].pack("V") + first + second + "reserved".b + tail) }

    it "types the UniversalFontId list and reserved bytes and round-trips" do
      wire, same = round_trip(bytes)

      expect(same).to be(true)
      expect(wire.u_num_linked_ufi).to eq(2)
      expect(wire.ufis).to eq([{ ufi_checksum: 0x8000_0001, ufi_index: 0xFFFF_FFFF },
                               { ufi_checksum: 0x1234_5678, ufi_index: 7 }])
      expect(wire.reserved).to eq("reserved")
      expect(wire.trailing.to_s).to eq(tail)
      expect(wire.ufi_checksum(1)).to eq(0x1234_5678)
    end

    it "keeps a count larger than the record as trailing bytes of the same class" do
      short = record(119, [9].pack("V") + first)
      wire, same = round_trip(short)

      expect(wire).to be_a(records::SetLinkedUfis)
      expect(same).to be(true)
      expect(wire.u_num_linked_ufi).to eq(9)
      expect { wire.ufis }.to raise_error(ArgumentError)
      expect(wire.trailing.to_s).to eq(first)
    end

    it "builds from field values" do
      built = records::SetLinkedUfis.new(i_type: 119, n_size: bytes.bytesize, u_num_linked_ufi: 2,
                                         ufis: [{ ufi_checksum: 0x8000_0001, ufi_index: 0xFFFF_FFFF },
                                                { ufi_checksum: 0x1234_5678, ufi_index: 7 }],
                                         reserved: "reserved", trailing: tail)
      expect(built.to_binary_s).to eq(bytes)
    end

    it "survives Marshal" do
      copy = Marshal.load(Marshal.dump(records::SetLinkedUfis.read(bytes)))
      expect(copy.to_binary_s).to eq(bytes)
      expect(copy.ufi_bytes(1)).to eq(second)
    end
  end

  describe "ForceUfiMapping" do
    let(:bytes) { record(109, [0x8000_0001, 3].pack("V2") + tail) }

    it "types the UniversalFontId and round-trips" do
      wire, same = round_trip(bytes)

      expect(same).to be(true)
      expect([wire.ufi_checksum, wire.ufi_index]).to eq([0x8000_0001, 3])
      expect(wire.trailing.to_s).to eq(tail)
      expect(records::ForceUfiMapping.new(i_type: 109, n_size: bytes.bytesize, ufi_checksum: 0x8000_0001,
                                          ufi_index: 3, trailing: tail).to_binary_s).to eq(bytes)
    end

    it "keeps a body shorter than the identifier as trailing bytes of the same class" do
      wire, same = round_trip(record(109, "\1".b * 7))

      expect(wire).to be_a(records::ForceUfiMapping)
      expect(same).to be(true)
      expect { wire.ufi_checksum }.to raise_error(ArgumentError)
      expect(wire.trailing.to_s).to eq("\1".b * 7)
    end
  end

  describe "building from body bytes alone" do
    let(:body) { "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789abcdefgh".b }

    { ForceUfiMapping: 8, SetLinkedUfis: 8, PolyTextOutW: 8, PolyTextOutA: 8, SmallTextOut: 36 }.each do |name, fixed|
      it "keeps the bytes passed as the only argument to #{name}.new" do
        klass = records.const_get(name)
        wire = klass.new(body: body)
        expected = ("\0".b * fixed) + body

        expect(wire.to_binary_s).to eq(expected)
        expect(wire.body).to eq(body)
        expect(klass.new("body" => body).to_binary_s).to eq(expected)
      end
    end
  end
end
