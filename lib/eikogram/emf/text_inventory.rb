# frozen_string_literal: true

require "eikogram/emf/text/utf16"

module Eikogram
  module Emf
    # Strings drawn by ExtTextOutW, PolyTextOutW, SmallTextOut and the EMF+
    # DrawString and DrawDriverString records, decoded through Text::Utf16.
    #
    # Each Entry holds the record kind, the decoded text (nil when the string
    # bytes are missing or out of range, or for a DrawDriverString without
    # CmapLookup, whose glyphs are indices, not text), the font in effect, the
    # absolute file offset of the record and the decode diagnostics
    # (Text::Utf16::Problem: :embedded_nul, :unpaired_surrogate, :odd_length,
    # plus :truncated when the string bytes cannot be read).
    #
    # `font` is a FontRef or nil. For EMR it is the font selected when the record
    # is reached: handle is the object handle, face_name the name given to
    # CreateFontIndirectW (nil for a stock font). For EMF+ it is the record's
    # font object id and the family name of the object defined under that id.
    #
    # SmallTextOut strings with the ETO_SMALL_CHARS option hold one byte per
    # character; the text is SmallTextOut#text (Windows-1252, as for
    # ExtTextOutA), and an embedded NUL byte is still reported.
    module TextInventory
      Entry = Struct.new(:kind, :text, :font, :offset, :diagnostics, keyword_init: true)
      FontRef = Struct.new(:handle, :face_name, keyword_init: true)

      EMR_SELECT_OBJECT = 37
      EMR_DELETE_OBJECT = 40
      EMR_SAVE_DC = 33
      EMR_RESTORE_DC = 34
      EMR_TEXT_KINDS = { 84 => :ext_text_out_w, 97 => :poly_text_out_w, 108 => :small_text_out }.freeze
      EMR_CREATE_FONT_INDIRECT_W = 82
      STOCK_FONTS = [0x8000000A, 0x8000000B, 0x8000000C, 0x8000000D, 0x8000000E, 0x80000010, 0x80000011].freeze
      PLUS_KINDS = { 0x401C => :emf_plus_draw_string, 0x4036 => :emf_plus_draw_driver_string }.freeze
      SMALL_CHARS = 0x200
      truncated = Text::Utf16::Problem.new(code: :truncated, byte_offset: 0).freeze
      TRUNCATED = [truncated].freeze

      module_function

      def call(metafile)
        entries = emr_entries(metafile)
        entries.concat(plus_entries(metafile.emf_plus_stream)) if metafile.emf_plus_stream
        entries.each do |entry|
          entry.diagnostics.freeze
          entry.freeze
        end
        entries.freeze
      end

      def emr_entries(metafile)
        fonts = {}
        current = nil
        saved = []
        entries = []
        metafile.records.each do |record|
          wire = record.respond_to?(:wire) ? record.wire : nil
          case record.type_id
          when EMR_CREATE_FONT_INDIRECT_W then fonts[wire.ih_object.to_i] = font_name(wire) if created_font?(wire)
          when EMR_SELECT_OBJECT then current = select_font(wire, fonts, current)
          when EMR_DELETE_OBJECT then forget(wire, fonts)
          when EMR_SAVE_DC then saved.push(current)
          when EMR_RESTORE_DC then current = restore_font(wire, saved, current)
          else entries.concat(emr_text(record, wire, current_font(current, fonts)))
          end
        end
        entries
      end
      private_class_method :emr_entries

      # RestoreDC: a negative count is relative to the latest SaveDC, a positive
      # one is the 1-based index of an earlier SaveDC. An invalid one is ignored.
      def restore_font(wire, saved, current)
        return current unless wire.respond_to?(:saved_dc)

        count = wire.saved_dc.to_i
        index = count.negative? ? saved.size + count : count - 1
        return current unless index >= 0 && index < saved.size

        font = saved[index]
        saved.slice!(index..)
        font
      end
      private_class_method :restore_font

      def created_font?(wire)
        wire.is_a?(Emr::Binary::Records::CreateFontIndirectW)
      end
      private_class_method :created_font?

      def font_name(wire)
        font = wire.elw
        font = font.log_font if font.respond_to?(:log_font)
        units = font.facename.to_a.take_while { |unit| !unit.zero? }
        Text::Utf16.decode(units.pack("v*")).string
      end
      private_class_method :font_name

      def select_font(wire, fonts, current)
        return current unless wire.respond_to?(:ih_object)

        handle = wire.ih_object.to_i
        fonts.key?(handle) || STOCK_FONTS.include?(handle) ? handle : current
      end
      private_class_method :select_font

      def forget(wire, fonts)
        fonts.delete(wire.ih_object.to_i) if wire.respond_to?(:ih_object)
      end
      private_class_method :forget

      def current_font(handle, fonts)
        handle && FontRef.new(handle: handle, face_name: fonts[handle]).freeze
      end
      private_class_method :current_font

      def emr_text(record, wire, font)
        case wire
        when Emr::Binary::Records::ExtTextOutW then [ext_text_entry(record, wire, font)]
        when Emr::Binary::Records::SmallTextOut then [small_text_entry(record, wire, font)]
        when Emr::Binary::Records::PolyTextOutW then poly_text_entries(record, wire, font)
        when Emr::Binary::Records::Raw then raw_text_entries(record, font)
        else []
        end
      end
      private_class_method :emr_text

      # Recovery keeps a damaged text record as Raw bytes: its string is unreadable.
      def raw_text_entries(record, font)
        kind = EMR_TEXT_KINDS[record.type_id]
        kind ? [missing(kind, 1, font, record.offset)] : []
      end
      private_class_method :raw_text_entries

      def ext_text_entry(record, wire, font)
        bytes = wire.string_bytes
        return decoded(:ext_text_out_w, bytes, font, record.offset) if bytes

        missing(:ext_text_out_w, wire.n_chars.to_i, font, record.offset)
      end
      private_class_method :ext_text_entry

      def small_text_entry(record, wire, font)
        bytes = wire.text_bytes
        return decoded(:small_text_out, bytes, font, record.offset) unless wire.fu_options.to_i.anybits?(SMALL_CHARS)

        # The text is the record's own Windows-1252 reading; widening each byte
        # to a UTF-16 unit only finds the embedded NULs.
        diagnostics = Text::Utf16.decode(bytes.unpack("C*").pack("v*")).diagnostics
        Entry.new(kind: :small_text_out, text: wire.text, font: font, offset: record.offset, diagnostics: diagnostics)
      rescue ArgumentError
        missing(:small_text_out, 1, font, record.offset)
      end
      private_class_method :small_text_entry

      def poly_text_entries(record, wire, font)
        Array.new(wire.c_strings) { |index| decoded(:poly_text_out_w, wire.text_bytes(index), font, record.offset) }
      rescue ArgumentError
        [missing(:poly_text_out_w, 1, font, record.offset)]
      end
      private_class_method :poly_text_entries

      def decoded(kind, bytes, font, offset)
        result = Text::Utf16.decode(bytes)
        Entry.new(kind: kind, text: result.string, font: font, offset: offset, diagnostics: result.diagnostics)
      end
      private_class_method :decoded

      # A string with no characters is empty text; one that should have bytes
      # but whose range leaves the record is unreadable.
      def missing(kind, char_count, font, offset)
        return Entry.new(kind: kind, text: "", font: font, offset: offset, diagnostics: []) if char_count.zero?

        Entry.new(kind: kind, text: nil, font: font, offset: offset, diagnostics: TRUNCATED.dup)
      end
      private_class_method :missing

      def plus_entries(stream)
        handles = stream.records
        offsets = handles.to_h { |handle| [handle.record, plus_offset(handle)] }.compare_by_identity
        fonts = {}
        entries = []
        EmfPlus::ObjectChain.call(handles.map(&:record)).each do |item|
          if item.is_a?(EmfPlus::ObjectChain::LogicalObject)
            fonts[item.emf_object_id] = item.body.family_name if item.object_type == EmfPlus::Objects::FONT
          else
            entry = plus_text(item, fonts, offsets[item])
            entries << entry if entry
          end
        end
        entries
      end
      private_class_method :plus_entries

      def plus_offset(handle)
        handle.comment_offset && (handle.comment_offset + 16 + handle.offset)
      end
      private_class_method :plus_offset

      def plus_text(record, fonts, offset)
        kind = case record
               when EmfPlus::Records::DrawString, EmfPlus::Records::DrawDriverString then PLUS_KINDS.fetch(record.class::TYPE)
               when EmfPlus::Records::Unknown then PLUS_KINDS[record.type]
               end
        return unless kind

        id = record.flags & 0x00FF
        font = FontRef.new(handle: id, face_name: fonts[id]).freeze
        if record.is_a?(EmfPlus::Records::Unknown)
          # The parser kept a damaged text record as raw bytes: the string is unreadable.
          return Entry.new(kind: kind, text: nil, font: font, offset: offset, diagnostics: TRUNCATED.dup)
        end

        Entry.new(kind: kind, text: record.text, font: font, offset: offset, diagnostics: record.text_diagnostics)
      end
      private_class_method :plus_text
    end
  end
end
