# frozen_string_literal: true

require "spec_helper"
require_relative "../../fixtures/emf-color-text/generate"

RSpec.describe "Colour- and text-critical EMF corpus" do
  directory = File.expand_path("../../fixtures/emf-color-text", __dir__)

  # The record each case exists to exercise (MS-EMF record type ids).
  targets = {
    "alpha-blend.emf" => [114],              # EMR_ALPHABLEND
    "dib-pattern-brush.emf" => [94],         # EMR_CREATEDIBPATTERNBRUSHPT
    "font-face-weight.emf" => [82, 84],      # EMR_EXTCREATEFONTINDIRECTW, EMR_EXTTEXTOUTW
    "gradient-rect.emf" => [118],            # EMR_GRADIENTFILL
    "gradient-triangle.emf" => [118],
    "mono-pattern-brush.emf" => [93],        # EMR_CREATEMONOBRUSH
    "palette.emf" => [49, 48, 52],           # EMR_CREATEPALETTE, EMR_SELECTPALETTE, EMR_REALIZEPALETTE
    "text-align.emf" => [22, 84],            # EMR_SETTEXTALIGN
    "text-cjk-emoji.emf" => [82, 84],
    "text-glyph-index.emf" => [84]
  }

  it "commits exactly the files the generator writes, byte for byte" do
    expect(Dir.children(directory).grep(/\.emf\z/).sort).to eq(EmfColorText.files.keys.sort)
    expect(targets.keys.sort).to eq(EmfColorText.files.keys.sort)
    EmfColorText.files.each do |name, bytes|
      expect(File.binread(File.join(directory, name))).to eq(bytes), "#{name} is stale; run generate.rb"
    end
  end

  targets.each do |name, types|
    it "parses #{name} cleanly, round-trips it and carries its target records" do
      bytes = File.binread(File.join(directory, name))
      metafile = Eikogram::Emf.parse(bytes)

      aggregate_failures do
        expect(metafile.errors).to be_empty
        expect(Eikogram::Emf.serialize(metafile)).to eq(bytes)
        expect(bytes.unpack1("V", offset: 48)).to eq(bytes.bytesize) # nBytes
        expect(bytes).not_to include("EMF+".b)
        expect(metafile.records.map(&:type_id)).to include(*types)
      end
    end
  end

  # The README calls the libemf2svg references pending. They may only arrive as a complete
  # set, one <name>.svg per case, never as orphans or a partial set.
  it "holds either no reference SVGs or exactly one beside every EMF" do
    emfs = Dir.children(directory).grep(/\.emf\z/).map { |name| name.delete_suffix(".emf") }.sort
    svgs = Dir.children(directory).grep(/\.svg\z/).map { |name| name.delete_suffix(".svg") }.sort
    readme = File.read(File.expand_path("../../fixtures/README.adoc", __dir__))

    if svgs.empty?
      expect(readme).to include("=== libemf2svg references (pending)")
    else
      expect(svgs).to eq(emfs)
      expect(readme).not_to include("(pending)")
    end
  end

  # LogPaletteEntry bytes as GDI writes them: Windows PALETTEENTRY order (red, green, blue,
  # flags). The real fixture test-164.emf anchors that order: its 16-entry palette only reads as
  # the VGA colours (black, maroon, green, olive, navy, purple, ...) that way.
  palette_entries = lambda do |bytes|
    record = Eikogram::Emf.parse(bytes).records.find { |r| r.type_id == 49 } # EMR_CREATEPALETTE
    count = bytes.unpack1("v", offset: record.offset + 14)
    (0...count).map { |i| bytes.unpack("C4", offset: record.offset + 16 + (i * 4)) }
  end

  it "reads the real corpus palette as VGA colours in PALETTEENTRY byte order" do
    vga = palette_entries.call(File.binread(File.expand_path("../../fixtures/emf/test-164.emf", __dir__)))
    expect(vga.first(6)).to eq([[0, 0, 0, 0], [128, 0, 0, 0], [0, 128, 0, 0],
                                [128, 128, 0, 0], [0, 0, 128, 0], [128, 0, 128, 0]])
  end

  it "stores palette.emf's entries in the same byte order, so they decode to the intended colours" do
    entries = palette_entries.call(File.binread(File.join(directory, "palette.emf")))
    expect(entries).to eq([[255, 0, 0, 0], [0, 160, 0, 0], [0, 0, 255, 0],
                           [255, 200, 0, 0], [128, 0, 128, 0], [0, 200, 200, 0]])
  end

  it "keeps the glyph-index and Unicode text cases distinct" do
    glyphs = File.binread(File.join(directory, "text-glyph-index.emf"))
    texts = Eikogram::Emf.parse(glyphs).records.select { |record| record.type_id == 84 }
    # EmrText.Options sits 52 bytes into EMR_EXTTEXTOUTW: ETO_GLYPH_INDEX, plus ETO_CLIPPED, then none.
    expect(texts.map { |record| glyphs.unpack1("V", offset: record.offset + 52) }).to eq([0x10, 0x14, 0])

    # EmrText.Rectangle (offset 56) is the clip box GDI applies under ETO_CLIPPED; Bounds only
    # reports the extent. The clipped run must carry a non-empty box that cuts the run short.
    texts.each do |record|
      options = glyphs.unpack1("V", offset: record.offset + 52)
      left, top, right, bottom = glyphs.unpack("l<4", offset: record.offset + 56)
      x = glyphs.unpack1("l<", offset: record.offset + 36)
      count = glyphs.unpack1("V", offset: record.offset + 44)
      off_dx = glyphs.unpack1("V", offset: record.offset + 72)
      run_right = x + glyphs.unpack("V#{count}", offset: record.offset + off_dx).sum
      if options.anybits?(0x04)
        expect([left < right, top < bottom]).to eq([true, true])
        expect(left).to be <= x
        expect(right).to be_between(x + 1, run_right - 1)
      else
        expect([left, top, right, bottom]).to eq([0, 0, -1, -1])
      end
    end

    cjk = File.binread(File.join(directory, "text-cjk-emoji.emf"))
    expect(cjk).to include("😀".encode("UTF-16LE").b)
    expect(cjk).to include("漢字".encode("UTF-16LE").b)
  end
end
