# frozen_string_literal: true

module Eikogram
  module Emf
    module Text
      # 8-bit ANSI text decoded with the code page of a LOGFONT lfCharSet
      # (MS-WMF 2.1.1.5 CharacterSet). Same result shape as Text::Utf16: a UTF-8
      # string, with U+FFFD for each unmappable byte run, plus typed diagnostics.
      module Ansi
        Result = Struct.new(:string, :encoding, :diagnostics, keyword_init: true)
        # Offsets are zero-based bytes within the supplied text; nil when the
        # problem concerns the whole string (no font, unknown charset).
        Problem = Struct.new(:code, :byte_offset, keyword_init: true)

        SYMBOL_CHARSET = 2
        FALLBACK = Encoding::Windows_1252

        # Windows code pages for each charset; the CJK charsets use the Windows
        # variants (CP932, CP936, CP949, CP950) of Shift_JIS, GBK, UHC and Big5.
        ENCODINGS = {
          0 => Encoding::Windows_1252,    # ANSI_CHARSET
          1 => Encoding::Windows_1252,    # DEFAULT_CHARSET (system locale; assumed Western)
          128 => Encoding::Windows_31J,   # SHIFTJIS_CHARSET
          129 => Encoding::CP949,         # HANGUL_CHARSET
          134 => Encoding::GBK,           # GB2312_CHARSET
          136 => Encoding::CP950,         # CHINESEBIG5_CHARSET
          161 => Encoding::Windows_1253,  # GREEK_CHARSET
          162 => Encoding::Windows_1254,  # TURKISH_CHARSET
          163 => Encoding::Windows_1258,  # VIETNAMESE_CHARSET
          177 => Encoding::Windows_1255,  # HEBREW_CHARSET
          178 => Encoding::Windows_1256,  # ARABIC_CHARSET
          186 => Encoding::Windows_1257,  # BALTIC_CHARSET
          204 => Encoding::Windows_1251,  # RUSSIAN_CHARSET
          222 => Encoding::Windows_874,   # THAI_CHARSET
          238 => Encoding::Windows_1250,  # EASTEUROPE_CHARSET
          255 => Encoding::IBM437         # OEM_CHARSET
        }.freeze

        # Ruby knows Windows-1258 but has no converter for it, so its upper half
        # is tabled here (Unicode's CP1258.TXT); nil marks an undefined byte.
        # Combining tone marks (0xCC, 0xD2, 0xDE, 0xEC, 0xF2) stay as decomposed
        # code points, as Windows writes them.
        WINDOWS_1258_HIGH = [
          0x20AC, nil, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
          0x02C6, 0x2030, nil, 0x2039, 0x0152, nil, nil, nil,
          nil, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
          0x02DC, 0x2122, nil, 0x203A, 0x0153, nil, nil, 0x0178,
          *(0xA0..0xBF),
          0x00C0, 0x00C1, 0x00C2, 0x0102, 0x00C4, 0x00C5, 0x00C6, 0x00C7,
          0x00C8, 0x00C9, 0x00CA, 0x00CB, 0x0300, 0x00CD, 0x00CE, 0x00CF,
          0x0110, 0x00D1, 0x0309, 0x00D3, 0x00D4, 0x01A0, 0x00D6, 0x00D7,
          0x00D8, 0x00D9, 0x00DA, 0x00DB, 0x00DC, 0x01AF, 0x0303, 0x00DF,
          0x00E0, 0x00E1, 0x00E2, 0x0103, 0x00E4, 0x00E5, 0x00E6, 0x00E7,
          0x00E8, 0x00E9, 0x00EA, 0x00EB, 0x0301, 0x00ED, 0x00EE, 0x00EF,
          0x0111, 0x00F1, 0x0323, 0x00F3, 0x00F4, 0x01A1, 0x00F6, 0x00F7,
          0x00F8, 0x00F9, 0x00FA, 0x00FB, 0x00FC, 0x01B0, 0x20AB, 0x00FF
        ].freeze

        module_function

        # The Ruby encoding for an lfCharSet, or nil when it has none (unknown
        # values, and SYMBOL_CHARSET, whose bytes are glyph indices).
        def encoding_for(charset)
          ENCODINGS[charset]
        end

        # +charset+ is the selected font's lfCharSet, or nil when no font is
        # selected. Symbol text stays as binary bytes; a missing font or an
        # unknown charset falls back to Windows-1252 with a diagnostic.
        def decode(bytes, charset)
          bytes = bytes.b
          return Result.new(string: bytes, encoding: Encoding::BINARY, diagnostics: []) if charset == SYMBOL_CHARSET

          encoding = encoding_for(charset)
          diagnostics = []
          # Nothing is decoded from an empty string (e.g. an ETO_OPAQUE fill), so no fallback is reported.
          diagnostics << Problem.new(code: charset.nil? ? :no_font_selected : :unknown_charset) unless encoding || bytes.empty?
          encoding ||= FALLBACK
          string = transcode(bytes, encoding, diagnostics)
          Result.new(string: string, encoding: encoding, diagnostics: diagnostics)
        end

        def transcode(bytes, encoding, diagnostics)
          output = +""
          offset = 0
          bytes.dup.force_encoding(encoding).each_char do |char|
            output << (to_utf8(char) || unmappable(diagnostics, offset))
            offset += char.bytesize
          end
          output
        end
        private_class_method :transcode

        def to_utf8(char)
          return cp1258_char(char.ord) if char.encoding == Encoding::Windows_1258

          char.encode(Encoding::UTF_8) if char.valid_encoding?
        rescue EncodingError
          nil
        end
        private_class_method :to_utf8

        def cp1258_char(byte)
          code = byte < 0x80 ? byte : WINDOWS_1258_HIGH[byte - 0x80]
          code&.chr(Encoding::UTF_8)
        end
        private_class_method :cp1258_char

        def unmappable(diagnostics, offset)
          diagnostics << Problem.new(code: :unmappable_byte, byte_offset: offset)
          "�"
        end
        private_class_method :unmappable
      end
    end
  end
end
