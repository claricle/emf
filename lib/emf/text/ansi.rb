# frozen_string_literal: true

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
        diagnostics << Problem.new(code: charset.nil? ? :no_font_selected : :unknown_charset) unless encoding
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
        char.encode(Encoding::UTF_8) if char.valid_encoding?
      rescue EncodingError
        nil
      end
      private_class_method :to_utf8

      def unmappable(diagnostics, offset)
        diagnostics << Problem.new(code: :unmappable_byte, byte_offset: offset)
        "�"
      end
      private_class_method :unmappable
    end
  end
end
