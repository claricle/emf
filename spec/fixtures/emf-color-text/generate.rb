# frozen_string_literal: true

# Writes the colour- and text-critical EMF fixtures in this directory.
#
#   ruby spec/fixtures/emf-color-text/generate.rb          # rewrite the .emf files
#   ruby spec/fixtures/emf-color-text/generate.rb --check  # fail if a committed file differs
#
# Every byte is packed here from MS-EMF record layouts; nothing comes from a parser or a
# rendering library, so the output depends only on this file. The fixtures are plain EMF
# (no EMF+ comments) and use one picture frame: 400 x 300 logical units in MM_TEXT on a
# 1024 x 768 px, 320 x 240 mm reference device.
module EmfColorText
  DESCRIPTION_APP = "claricle emf colour/text corpus"
  WIDTH = 400
  HEIGHT = 300
  DEVICE_PX = [1024, 768].freeze
  DEVICE_MM = [320, 240].freeze

  NULL_PEN = 0x8000_0008
  TRANSPARENT = 1
  OPAQUE = 2

  # One EMF under construction: records are appended in order and the header is built last,
  # so nBytes, nRecords and nHandles always agree with the body.
  class Builder
    def initialize(name)
      @name = name
      @records = []
      @handles = 0
    end

    def record(type, body = "".b)
      body = pad4(body.b)
      @records << ([type, 8 + body.bytesize].pack("V2") + body)
      self
    end

    def handle
      @handles += 1
    end

    def bytes
      eof = [14, 20, 0, 16, 20].pack("V5")
      body = @records.join + eof
      header = header(body.bytesize, @records.size + 2)
      header + body
    end

    private

    def header(body_bytes, records)
      description = utf16("#{DESCRIPTION_APP}\0#{@name}\0\0")
      size = 108 + pad4(description).bytesize
      frame = [0, 0, ((WIDTH * DEVICE_MM[0] * 100) / DEVICE_PX[0]) - 1, ((HEIGHT * DEVICE_MM[1] * 100) / DEVICE_PX[1]) - 1]
      [1, size].pack("V2") +
        [0, 0, WIDTH - 1, HEIGHT - 1].pack("l<4") + frame.pack("l<4") +
        [0x464D_4520, 0x0001_0000, size + body_bytes, records].pack("V4") +
        [@handles + 1, 0].pack("v2") +
        [description.bytesize / 2, 108, 0].pack("V3") +
        (DEVICE_PX + DEVICE_MM).pack("l<4") +
        [0, 0, 0].pack("V3") + DEVICE_MM.map { |mm| mm * 1000 }.pack("l<2") +
        pad4(description)
    end

    def utf16(text) = text.encode("UTF-16LE").b

    def pad4(data) = data + ("\0".b * (-data.bytesize % 4))
  end

  module_function

  def utf16(text) = text.encode("UTF-16LE").b

  def rgb(red, green, blue) = red | (green << 8) | (blue << 16)

  def rect(left, top, right, bottom) = [left, top, right, bottom].pack("l<4")

  def preamble(emf, bk_mode: TRANSPARENT)
    emf.record(17, [1].pack("V"))         # EMR_SETMAPMODE MM_TEXT
    emf.record(18, [bk_mode].pack("V"))   # EMR_SETBKMODE
    emf.record(37, [NULL_PEN].pack("V"))  # EMR_SELECTOBJECT NULL_PEN: fills only
  end

  def solid_brush(emf, colour)
    index = emf.handle
    emf.record(39, [index, 0, colour, 0].pack("V4")) # EMR_CREATEBRUSHINDIRECT BS_SOLID
    index
  end

  def select(emf, index) = emf.record(37, [index].pack("V"))

  def delete(emf, index) = emf.record(40, [index].pack("V"))

  def rectangle(emf, *box) = emf.record(43, rect(*box))

  # BITMAPINFOHEADER (+ colour table) and bottom-up pixel rows padded to 4 bytes.
  def dib(width, height, bit_count, rows, colour_table: "".b)
    stride = (((width * bit_count) + 31) / 32) * 4
    bits = rows.reverse.map { |row| row.b.ljust(stride, "\0") }.join
    info = [40, width, height, 1, bit_count, 0, bits.bytesize, 2835, 2835,
            colour_table.bytesize / 4, 0].pack("Vl<l<vvVVl<l<VV")
    [info + colour_table, bits]
  end

  # EMR_CREATEMONOBRUSH / EMR_CREATEDIBPATTERNBRUSHPT: header fields, then BMI, then bits.
  def dib_brush(emf, type, usage, bmi, bits)
    index = emf.handle
    off_bmi = 32
    off_bits = off_bmi + bmi.bytesize
    emf.record(type, [index, usage, off_bmi, bmi.bytesize, off_bits, bits.bytesize].pack("V6") + bmi + bits)
    index
  end

  # LogFontPanose (320 bytes): LogFont, FullName, Style, then the Panose block.
  def font(emf, face, height:, weight: 400, italic: 0, charset: 1, escapement: 0)
    index = emf.handle
    logfont = [height, 0, escapement, escapement, weight].pack("l<5") +
              [italic, 0, 0, charset, 0, 0, 0, 0].pack("C8") + utf16(face).ljust(64, "\0")
    panose = utf16(face).ljust(128, "\0") + ("\0".b * 64) + [0, 0, 0, 0, 0, 0].pack("V6") + ("\0".b * 12)
    emf.record(82, [index].pack("V") + logfont + panose)
    index
  end

  # EMR_EXTTEXTOUTW. `units` are UTF-16 code units, or glyph indices with ETO_GLYPH_INDEX.
  # `clip` is EmrText.Rectangle, the box ETO_CLIPPED/ETO_OPAQUE act on; without it the
  # rectangle is empty. Bounds only reports the drawn extent, so a clipped run reports the clip.
  def text_out(emf, x, y, units, advance:, options: 0, clip: nil)
    count = units.size
    string = units.pack("v*")
    string += "\0\0".b if string.bytesize % 4 != 0
    off_string = 76
    off_dx = off_string + string.bytesize
    bounds = clip || [x, y - 40, x + (advance * count), y + 40]
    body = rect(*bounds) + [1].pack("V") + [1.0, 1.0].pack("e2") +
           [x, y].pack("l<2") + [count, off_string, options].pack("V3") + rect(*(clip || [0, 0, -1, -1])) +
           [off_dx].pack("V") + string + ([advance] * count).pack("V*")
    emf.record(84, body)
  end

  def text(emf, x, y, string, advance:, **kwargs)
    text_out(emf, x, y, string.encode("UTF-16LE").unpack("v*"), advance: advance, **kwargs)
  end

  def text_colour(emf, colour) = emf.record(24, [colour].pack("V"))

  def bk_colour(emf, colour) = emf.record(25, [colour].pack("V"))

  def text_align(emf, mode) = emf.record(22, [mode].pack("V"))

  def move_to(emf, x, y) = emf.record(27, [x, y].pack("l<2"))

  def line_to(emf, x, y) = emf.record(54, [x, y].pack("l<2"))

  def cross(emf, x, y)
    move_to(emf, x - 6, y)
    line_to(emf, x + 6, y)
    move_to(emf, x, y - 6)
    line_to(emf, x, y + 6)
  end

  def thin_pen(emf, colour)
    index = emf.handle
    emf.record(38, [index, 0, 1, 0, colour].pack("Vl<l<l<V")) # EMR_CREATEPEN PS_SOLID 1
    index
  end

  # Palette: EMR_CREATEPALETTE, EMR_SELECTPALETTE, EMR_REALIZEPALETTE, then brushes whose
  # COLORREFs are PALETTEINDEX (0x01) and PALETTERGB (0x02) values next to a plain RGB one.
  def palette
    emf = Builder.new("palette")
    preamble(emf)
    entries = [[255, 0, 0], [0, 160, 0], [0, 0, 255], [255, 200, 0], [128, 0, 128], [0, 200, 200]]
    pal = emf.handle
    # LogPaletteEntry bytes in the order GDI writes them, Windows PALETTEENTRY (red, green, blue,
    # flags). MS-EMF 2.2.18 draws the fields as Reserved, Blue, Green, Red, but real files such as
    # spec/fixtures/emf/test-164.emf (a VGA palette) carry red first.
    emf.record(49, [pal, 0x0300, entries.size].pack("Vvv") +
                   entries.map { |r, g, b| [r, g, b, 0].pack("C4") }.join)
    emf.record(48, [pal].pack("V"))
    emf.record(52)
    entries.each_index do |i|
      brush = solid_brush(emf, 0x0100_0000 | i)
      select(emf, brush)
      rectangle(emf, 20 + (i * 60), 20, 70 + (i * 60), 130)
      delete(emf, brush)
    end
    [[255, 0, 0], [0, 0, 255], [200, 100, 50]].each_with_index do |(r, g, b), i|
      brush = solid_brush(emf, 0x0200_0000 | rgb(r, g, b))
      select(emf, brush)
      rectangle(emf, 20 + (i * 120), 160, 120 + (i * 120), 280)
      delete(emf, brush)
    end
    emf.bytes
  end

  # Monochrome pattern brush: the 1 bpp DIB takes text colour for 0 bits and background
  # colour for 1 bits, so the same brush is painted under two colour pairs.
  def mono_pattern_brush
    emf = Builder.new("mono-pattern-brush")
    preamble(emf, bk_mode: OPAQUE)
    rows = [0x81, 0x42, 0x24, 0x18, 0x18, 0x24, 0x42, 0x81].map { |byte| [byte].pack("C") }
    bmi, bits = dib(8, 8, 1, rows, colour_table: [0, 0, 0, 0, 255, 255, 255, 0].pack("C8"))
    brush = dib_brush(emf, 93, 0, bmi, bits)
    select(emf, brush)
    text_colour(emf, rgb(200, 0, 0))
    bk_colour(emf, rgb(255, 255, 160))
    rectangle(emf, 20, 20, 190, 280)
    text_colour(emf, rgb(0, 0, 160))
    bk_colour(emf, rgb(160, 255, 160))
    rectangle(emf, 210, 20, 380, 280)
    delete(emf, brush)
    emf.bytes
  end

  # 24 bpp DIB pattern brush (DIB_RGB_COLORS): a four-colour 8 x 8 tile.
  def dib_pattern_brush
    emf = Builder.new("dib-pattern-brush")
    preamble(emf)
    quads = [[0, 0, 255], [0, 200, 0], [255, 0, 0], [0, 220, 255]] # BGR triples
    rows = (0...8).map do |y|
      (0...8).map { |x| quads[((y / 4) * 2) + (x / 4)].pack("C3") }.join
    end
    bmi, bits = dib(8, 8, 24, rows)
    brush = dib_brush(emf, 94, 0, bmi, bits)
    select(emf, brush)
    rectangle(emf, 20, 20, 380, 280)
    delete(emf, brush)
    emf.bytes
  end

  # EMR_ALPHABLEND: a 32 bpp source with premultiplied per-pixel alpha (AC_SRC_ALPHA) and a
  # constant alpha of 0x80, drawn over an opaque backdrop so the blend is visible.
  def alpha_blend
    emf = Builder.new("alpha-blend")
    preamble(emf)
    backdrop = solid_brush(emf, rgb(0, 0, 255))
    select(emf, backdrop)
    rectangle(emf, 100, 0, 300, 300)
    width = 16
    height = 16
    rows = (0...height).map do |y|
      (0...width).map do |x|
        alpha = ((x * 255) / (width - 1))
        red = 255 * alpha / 255
        green = (y < height / 2 ? 200 : 0) * alpha / 255
        [0, green, red, alpha].pack("C4") # BGRA, premultiplied
      end.join
    end
    bmi, bits = dib(width, height, 32, rows)
    fixed = 108
    body = rect(20, 20, 379, 279) + [20, 20, 360, 260].pack("l<4") +
           [0, 0, 0x80, 1].pack("C4") + [0, 0].pack("l<2") +
           [1.0, 0.0, 0.0, 1.0, 0.0, 0.0].pack("e6") +
           [0, 0, fixed, bmi.bytesize, fixed + bmi.bytesize, bits.bytesize].pack("V6") +
           [width, height].pack("l<2") + bmi + bits
    emf.record(114, body)
    delete(emf, backdrop)
    emf.bytes
  end

  def vertex(x, y, red, green, blue, alpha = 0) = [x, y, red, green, blue, alpha].pack("l<2v4")

  # EMR_GRADIENTFILL in GRADIENT_FILL_RECT_H (top) and GRADIENT_FILL_RECT_V (bottom). MS-EMF
  # sizes each index object as a 12-byte triangle in every mode, so a GradientRectangle is
  # followed by 4 bytes of padding.
  def gradient_rect
    emf = Builder.new("gradient-rect")
    preamble(emf)
    padded_index = [0, 1, 0].pack("V3")
    [[0, 20, 140], [1, 160, 280]].each do |mode, top, bottom|
      vertices = vertex(20, top, 0xFF00, 0, 0) + vertex(380, bottom, 0, 0, 0xFF00)
      emf.record(118, rect(20, top, 379, bottom - 1) + [2, 1, mode].pack("V3") + vertices + padded_index)
    end
    emf.bytes
  end

  # EMR_GRADIENTFILL in GRADIENT_FILL_TRIANGLE: two triangles sharing an edge, four vertices.
  def gradient_triangle
    emf = Builder.new("gradient-triangle")
    preamble(emf)
    vertices = vertex(20, 20, 0xFF00, 0, 0) + vertex(380, 20, 0, 0xFF00, 0) +
               vertex(380, 280, 0, 0, 0xFF00) + vertex(20, 280, 0xFF00, 0xFF00, 0)
    emf.record(118, rect(20, 20, 379, 279) + [4, 2, 2].pack("V3") + vertices + [0, 1, 2, 0, 2, 3].pack("V6"))
    emf.bytes
  end

  # Font face and weight: one line per (face, weight, italic), all with the same string.
  def font_face_weight
    emf = Builder.new("font-face-weight")
    preamble(emf)
    text_colour(emf, rgb(0, 0, 0))
    styles = [["Arial", 400, 0], ["Arial", 700, 0], ["Times New Roman", 400, 1],
              ["Times New Roman", 700, 1], ["Courier New", 100, 0], ["Courier New", 900, 0],
              ["Verdana", 400, 0], ["Georgia", 600, 1]]
    styles.each_with_index do |(face, weight, italic), i|
      handle = font(emf, face, height: -26, weight: weight, italic: italic)
      select(emf, handle)
      text(emf, 16, 32 + (i * 34), "Hamburgefonstiv 0123", advance: 15)
      delete(emf, handle)
    end
    emf.bytes
  end

  # CJK and emoji: Han, kana and Hangul in a CJK face, then astral-plane emoji whose
  # surrogate pairs each take one Dx entry per UTF-16 code unit, then a colour change mid-line.
  def text_cjk_emoji
    emf = Builder.new("text-cjk-emoji")
    preamble(emf)
    lines = [["MS Gothic", 128, "漢字かなカナ"], ["SimSun", 134, "简体中文测试"],
             ["Malgun Gothic", 129, "한국어 텍스트"], ["Segoe UI Emoji", 1, "😀👍🎨 ok"]]
    lines.each_with_index do |(face, charset, string), i|
      text_colour(emf, [rgb(0, 0, 0), rgb(160, 0, 0), rgb(0, 100, 0), rgb(0, 0, 160)][i])
      handle = font(emf, face, height: -32, charset: charset)
      select(emf, handle)
      text(emf, 20, 50 + (i * 60), string, advance: 30)
      delete(emf, handle)
    end
    emf.bytes
  end

  # ETO_GLYPH_INDEX: the string holds glyph indices, not characters. The indices are Arial's
  # for "Glyph" in Arial (Monotype) 5.x; another font maps them to other glyphs, which is the point.
  def text_glyph_index
    emf = Builder.new("text-glyph-index")
    preamble(emf)
    text_colour(emf, rgb(0, 0, 0))
    handle = font(emf, "Arial", height: -40)
    select(emf, handle)
    text_out(emf, 20, 80, [42, 79, 92, 83, 75], advance: 24, options: 0x10)
    # ETO_CLIPPED to a box ending at x = 80, partway through the third of five 24-unit glyphs.
    text_out(emf, 20, 160, [42, 79, 92, 83, 75], advance: 24, options: 0x10 | 0x04, clip: [20, 120, 80, 200])
    text(emf, 20, 240, "Glyph", advance: 24)
    delete(emf, handle)
    emf.bytes
  end

  # EMR_SETTEXTALIGN: every horizontal (left, centre, right) by vertical (top, baseline,
  # bottom) combination at a marked anchor, then TA_UPDATECP from a MoveTo.
  def text_align_cases
    emf = Builder.new("text-align")
    preamble(emf)
    pen = thin_pen(emf, rgb(255, 0, 0))
    select(emf, pen)
    handle = font(emf, "Arial", height: -20)
    select(emf, handle)
    text_colour(emf, rgb(0, 0, 0))
    verticals = [[0, "top"], [24, "base"], [8, "bottom"]]
    [[0, "L"], [6, "C"], [2, "R"]].each_with_index do |(horizontal, h_label), column|
      verticals.each_with_index do |(vertical, v_label), row|
        x = 70 + (column * 130)
        y = 40 + (row * 70)
        cross(emf, x, y)
        text_align(emf, horizontal | vertical)
        text(emf, x, y, "#{h_label}-#{v_label}", advance: 11)
      end
    end
    move_to(emf, 20, 270)
    text_align(emf, 1 | 24)
    text(emf, 0, 0, "update", advance: 11)
    text(emf, 0, 0, "-cp", advance: 11)
    delete(emf, handle)
    delete(emf, pen)
    emf.bytes
  end

  def files
    {
      "alpha-blend.emf" => alpha_blend,
      "dib-pattern-brush.emf" => dib_pattern_brush,
      "font-face-weight.emf" => font_face_weight,
      "gradient-rect.emf" => gradient_rect,
      "gradient-triangle.emf" => gradient_triangle,
      "mono-pattern-brush.emf" => mono_pattern_brush,
      "palette.emf" => palette,
      "text-align.emf" => text_align_cases,
      "text-cjk-emoji.emf" => text_cjk_emoji,
      "text-glyph-index.emf" => text_glyph_index
    }
  end
end

if $PROGRAM_NAME == __FILE__
  check = ARGV.delete("--check")
  abort "usage: ruby #{__FILE__} [--check]" unless ARGV.empty?
  stale = EmfColorText.files.reject do |name, bytes|
    path = File.join(__dir__, name)
    next File.file?(path) && File.binread(path) == bytes if check

    File.binwrite(path, bytes)
    true
  end
  abort "stale fixtures: #{stale.keys.join(', ')}" if check && !stale.empty?
  puts "#{check ? 'checked' : 'wrote'} #{EmfColorText.files.size} fixtures"
end
