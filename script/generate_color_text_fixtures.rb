#!/usr/bin/env ruby
# frozen_string_literal: true

# Regenerates spec/fixtures/emf-color-text: small EMFs, one colour- or
# text-critical case each. Each file is laid out record by record, parsed, and
# written by the gem's canonical serializer, so the stored bytes are exactly
# what Eikogram::Emf::Emr::Serializer emits and re-serialize to themselves.
#
#   safe-run bundle exec ruby script/generate_color_text_fixtures.rb

$LOAD_PATH.unshift(File.expand_path("../lib", __dir__))
require "fileutils"
require "eikogram-emf"

module ColorTextFixtures
  DIR = File.expand_path("../spec/fixtures/emf-color-text", __dir__)

  ETO_GLYPH_INDEX = 0x10
  ETO_RTLREADING = 0x80

  module_function

  def rec(type, body = "".b)
    [type, 8 + body.bytesize].pack("V2") + body
  end

  def rgb(red, green, blue) = [red, green, blue, 0].pack("C4")

  def create_brush(handle, style, color, hatch = 0)
    rec(39, [handle, style].pack("V2") + color + [hatch].pack("V"))
  end

  def select(handle) = rec(37, [handle].pack("V"))
  def rectangle(left, top, right, bottom) = rec(43, [left, top, right, bottom].pack("l<4"))
  def text_color(color) = rec(24, color)
  def bk_color(color) = rec(25, color)
  def bk_mode(mode) = rec(18, [mode].pack("V"))
  def text_align(flags) = rec(22, [flags].pack("V"))
  def layout(mode) = rec(115, [mode].pack("V"))

  # 1x1 32bpp or 8x8 1bpp DIB: [BITMAPINFO bytes, pixel bytes]
  def dib(width, height, bpp, colors, bits)
    info = [40, width, height, 1, bpp, 0, bits.bytesize, 0, 0, colors.bytesize / 4, 0].pack("Vl<2v2V2l<2V2")
    [info + colors, bits]
  end

  def mono_dib
    dib(8, 8, 1, rgb(0, 0, 0) + rgb(255, 255, 255), "\xAA\x00\x00\x00\x55\x00\x00\x00".b * 4)
  end

  def dib_brush(type, handle, usage, info, bits)
    base = 32
    pad = (4 - (info.bytesize % 4)) % 4
    off_bits = base + info.bytesize + pad
    body = [handle, usage, base, info.bytesize, off_bits, bits.bytesize].pack("V6")
    rec(type, body + info + ("\x00" * pad).b + bits)
  end

  def font(handle, face, charset, height: -16, weight: 400)
    name = face.encode("UTF-16LE").b.ljust(64, "\x00".b)
    logfont = [height, 0, 0, 0, weight].pack("l<5") + [0, 0, 0, charset, 0, 0, 0, 0].pack("C8") + name
    rec(82, [handle].pack("V") + logfont)
  end

  def text_w(text, x: 10, y: 40, options: 0, bytes: nil)
    data = bytes || text.encode("UTF-16LE").b
    count = bytes ? bytes.bytesize / 2 : text.encode("UTF-16LE").bytesize / 2
    pad = (4 - (data.bytesize % 4)) % 4
    off_dx = 76 + data.bytesize + pad
    head = [0, 0, 99, 99].pack("l<4") + [1, 0, 0].pack("V3") # bounds, graphics mode, scales
    text_part = [x, y].pack("l<2") + [count, 76, options].pack("V3") + [0, 0, 0, 0].pack("l<4") + [off_dx].pack("V")
    dx = ([8].pack("V") * count)
    rec(84, head + text_part + data + ("\x00" * pad).b + dx)
  end

  def gradient(vertices, mode, indices)
    bounds = [0, 0, 99, 99].pack("l<4")
    verts = vertices.map { |x, y, r, g, b, a| [x, y, r, g, b, a].pack("l<2v4") }.join
    grad_count = mode == 2 ? indices.size / 3 : indices.size / 2
    rec(118, bounds + [vertices.size, grad_count, mode].pack("V3") + verts + indices.pack("V*"))
  end

  def alpha_blend(alpha_format, const_alpha, pixel)
    info, bits = dib(1, 1, 32, "".b, pixel)
    body = [0, 0, 99, 99].pack("l<4") + [10, 10, 40, 40].pack("l<4") +
           [0, 0, const_alpha, alpha_format].pack("C4") + [0, 0].pack("l<2") +
           [1.0, 0, 0, 1.0, 0, 0].pack("e6") + rgb(0, 0, 0) + [0].pack("V") +
           [108, info.bytesize, 108 + info.bytesize, bits.bytesize].pack("V4") + [1, 1].pack("l<2")
    rec(114, body + info + bits)
  end

  def palette(handle, colors)
    entries = colors.map { |red, green, blue| [red, green, blue, 0].pack("C4") }.join
    rec(49, [handle].pack("V") + [0x300, colors.size].pack("v2") + entries)
  end

  def wrap(records, description: "")
    body = records.join + rec(14, [0, 16, 20].pack("V3"))
    desc = description.encode("UTF-16LE").b
    desc += "\x00\x00".b unless desc.empty?
    off_desc = desc.empty? ? 0 : 108
    pad = (4 - (desc.bytesize % 4)) % 4
    header_size = 108 + desc.bytesize + pad
    header = [1, header_size].pack("V2") + [0, 0, 99, 99].pack("l<4") + [0, 0, 2646, 2646].pack("l<4") +
             [0x464D4520, 0x10000, header_size + body.bytesize, records.size + 2].pack("V4") +
             [8, 0].pack("v2") + [desc.bytesize / 2, off_desc, 0].pack("V3") +
             [1024, 768, 320, 240].pack("l<4") + [0, 0, 0].pack("V3") + [0, 0].pack("l<2")
    header + desc + ("\x00" * pad).b + body
  end

  # name => [description, records]
  def cases = gradient_cases.merge(brush_cases, text_cases)

  def gradient_cases
    {
      "gradient_fill_rect_horizontal" =>
        ["GradientFill, GRADIENT_FILL_RECT_H, red to blue",
         [gradient([[0, 0, 0xFF00, 0, 0, 0], [99, 99, 0, 0, 0xFF00, 0]], 0, [0, 1])]],
      "gradient_fill_rect_vertical" =>
        ["GradientFill, GRADIENT_FILL_RECT_V, green to yellow with per-vertex alpha",
         [gradient([[0, 0, 0, 0xFF00, 0, 0x8000], [99, 99, 0xFF00, 0xFF00, 0, 0xFFFF]], 1, [0, 1])]],
      "gradient_fill_triangle" =>
        ["GradientFill, GRADIENT_FILL_TRIANGLE, three primary-colour vertices",
         [gradient([[50, 0, 0xFF00, 0, 0, 0], [0, 99, 0, 0xFF00, 0, 0], [99, 99, 0, 0, 0xFF00, 0]], 2, [0, 1, 2])]],
      "alpha_blend_constant" =>
        ["AlphaBlend with SourceConstantAlpha 128 and no per-pixel alpha",
         [alpha_blend(0, 128, [0x20, 0x40, 0xFF, 0x00].pack("C4"))]],
      "alpha_blend_per_pixel" =>
        ["AlphaBlend with AC_SRC_ALPHA, premultiplied half-transparent pixel",
         [alpha_blend(1, 255, [0x10, 0x20, 0x80, 0x80].pack("C4"))]]
    }
  end

  def brush_cases
    mono_info, mono_bits = mono_dib
    {
      "palette_indexed_brush" =>
        ["CreatePalette, SelectPalette, RealizePalette and a palette-index brush colour",
         [palette(1, [[255, 0, 0], [0, 255, 0], [0, 0, 255]]), rec(48, [1].pack("V")), rec(52),
          create_brush(2, 0, [1, 0, 0, 1].pack("C4")), select(2), rectangle(5, 5, 90, 90)]],
      "palette_rgb_brush" =>
        ["Palette-relative brush colour (PALETTERGB) over a realised palette",
         [palette(1, [[10, 20, 30], [200, 210, 220]]), rec(48, [1].pack("V")), rec(52),
          create_brush(2, 0, [200, 210, 220, 2].pack("C4")), select(2), rectangle(5, 5, 90, 90)]],
      "mono_pattern_brush" =>
        ["CreateMonoBrush: 8x8 1bpp pattern with set colours",
         [dib_brush(93, 1, 0, mono_info, mono_bits), select(1), text_color(rgb(255, 0, 0)),
          bk_color(rgb(0, 0, 255)), rectangle(5, 5, 90, 90)]],
      "dib_pattern_brush_mono" =>
        ["CreateDIBPatternBrushPt with a 1bpp DIB and DIB_RGB_COLORS usage",
         [dib_brush(94, 1, 0, mono_info, mono_bits), select(1), rectangle(5, 5, 90, 90)]],
      "hatch_brush_colors" =>
        ["Hatch brush (HS_DIAGCROSS) with a text and a background colour in opaque mode",
         [create_brush(1, 2, rgb(0, 128, 0), 5), select(1), bk_mode(2), bk_color(rgb(255, 255, 0)),
          rectangle(5, 5, 90, 90)]]
    }
  end

  def text_cases
    {
      "text_unicode_bmp" =>
        ["ExtTextOutW with BMP text: Latin, accented, Cyrillic and CJK",
         [font(1, "Arial", 1), select(1), text_color(rgb(0, 0, 0)), text_w("Aé Жю 日本")]],
      "text_surrogate_pair" =>
        ["ExtTextOutW with a surrogate pair (U+1F600) and nChars counting UTF-16 units",
         [font(1, "Segoe UI Emoji", 1), select(1), text_w("a\u{1F600}b")]],
      "text_unpaired_surrogate" =>
        ["ExtTextOutW with an unpaired high surrogate, kept as raw UTF-16 units",
         [font(1, "Arial", 1), select(1), text_w("", bytes: [0x61, 0xD83D, 0x62].pack("v*"))]],
      "text_glyph_index" =>
        ["ExtTextOutW with ETO_GLYPH_INDEX: the string holds glyph ids, not characters",
         [font(1, "Arial", 1), select(1), text_w("", options: ETO_GLYPH_INDEX, bytes: [3, 36, 68, 75].pack("v*"))]],
      "text_rtl_hebrew" =>
        ["Hebrew text with TA_RTLREADING, ETO_RTLREADING, LAYOUT_RTL and the HEBREW charset",
         [layout(1), font(1, "David", 177), select(1), text_align(0x100),
          text_w("שלום", options: ETO_RTLREADING)]],
      "text_rtl_arabic" =>
        ["Arabic text with ETO_RTLREADING and the ARABIC charset",
         [font(1, "Arial", 178), select(1), text_w("مرحبا", options: ETO_RTLREADING)]],
      "font_charset_shiftjis" =>
        ["SHIFTJIS_CHARSET font selecting Japanese text",
         [font(1, "MS Gothic", 128), select(1), text_w("日本語")]],
      "font_charset_symbol" =>
        ["SYMBOL_CHARSET font (Wingdings) with private-use code points",
         [font(1, "Wingdings", 2), select(1), text_w("", bytes: [0xF021, 0xF04A, 0xF0FC].pack("v*"))]]
    }
  end

  def readme(entries)
    lines = ["= Colour- and text-critical EMF fixtures", "",
             "Small EMFs, one case each, for colour and text paths the parity corpus covers thinly.",
             "Generated by `script/generate_color_text_fixtures.rb`; do not edit by hand.",
             "`spec/color_text_fixtures_spec.rb` checks that every file parses and serializes back to the same bytes.",
             "", "[cols=\"2,5\",options=\"header\"]", "|===", "|File |Covers"]
    entries.each { |name, description| lines << "|`#{name}.emf` |#{description}" }
    lines.push("|===", "")
    lines.join("\n")
  end

  def generate
    FileUtils.mkdir_p(DIR)
    entries = cases.map do |name, (description, records)|
      metafile = Eikogram::Emf.parse(wrap(records, description: name))
      raise "#{name}: #{metafile.errors.inspect}" unless metafile.ok?

      bytes = Eikogram::Emf::Emr::Serializer.call(metafile, canonical: true)
      File.binwrite(File.join(DIR, "#{name}.emf"), bytes)
      [name, description]
    end
    File.write(File.join(DIR, "README.adoc"), readme(entries))
    entries.size
  end
end

puts "wrote #{ColorTextFixtures.generate} fixtures" if $PROGRAM_NAME == __FILE__
