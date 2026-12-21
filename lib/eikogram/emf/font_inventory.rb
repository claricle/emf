# frozen_string_literal: true

require "eikogram/emf/text/utf16"

module Eikogram
  module Emf
    # Declared fonts, whether or not selected for drawing. These formats reference
    # fonts; they do not embed font programs. Entries, names and offsets are frozen.
    # Offsets are absolute file offsets of defining records (all chunks for EMF+).
    # WMF names retain their charset-dependent bytes; Unicode names are UTF-8.
    # EMF+ has no charset and only a bold bit: weight is 400 or 700, charset nil.
    #
    # `source` is the kind of defining record (:wmf_create_font_indirect,
    # :emr_create_font_indirect_w or :emf_plus_font). `embedded` is true when the
    # record carries a font program. None of the three kinds can: they hold only a
    # LOGFONT or EmfPlusFont description, so it is false for every entry.
    module FontInventory
      Entry = Struct.new(:face_name, :weight, :italic, :charset, :status, :offsets, :source, :embedded,
                         keyword_init: true)

      module_function

      def call(metafile)
        fonts = {}
        metafile.records.each do |record|
          if record.is_a?(Model::Wmf::Records::CreateFontIndirect)
            add(fonts, record.face_name.split("\0", 2).first || "".b, record, [record.offset],
                :wmf_create_font_indirect)
          elsif record.type_id == 82 && record.respond_to?(:wire)
            add_emr(fonts, record.wire, record.offset)
          end
        end
        add_plus(fonts, metafile.emf_plus_stream) if metafile.emf_plus_stream
        fonts.each_value do |entry|
          entry.offsets.freeze
          entry.freeze
        end
        fonts.values.freeze
      end

      def add_emr(fonts, wire, offset)
        # Recovery keeps the original type ID even when the wire is Raw.
        return unless wire.is_a?(Emr::Binary::Records::CreateFontIndirectW)

        font = wire.elw
        font = font.log_font if font.respond_to?(:log_font)
        units = font.facename.to_a.take_while { |unit| !unit.zero? }
        add(fonts, Text::Utf16.decode(units.pack("v*")).string, font, [offset], :emr_create_font_indirect_w)
      end
      private_class_method :add_emr

      def add(fonts, name, font, offsets, source)
        store(fonts, name, font.weight.to_i, !font.italic.to_i.zero?, font.char_set.to_i, offsets, source)
      end
      private_class_method :add

      def store(fonts, name, weight, italic, charset, offsets, source)
        key = [name, weight, italic, charset, source]
        entry = fonts[key] ||= Entry.new(face_name: name.freeze, weight: weight, italic: italic,
                                         charset: charset, status: :referenced, offsets: [],
                                         source: source, embedded: false)
        entry.offsets.concat(offsets)
      end
      private_class_method :store

      def add_plus(fonts, stream)
        handles = stream.records
        offsets = handles.to_h do |handle|
          [handle.record, handle.comment_offset && (handle.comment_offset + 16 + handle.offset)]
        end
        EmfPlus::ObjectChain.call(handles.map(&:record)).each do |logical|
          next unless logical.is_a?(EmfPlus::ObjectChain::LogicalObject) && logical.object_type == EmfPlus::Objects::FONT

          font = logical.body
          flags = font.style_flags.to_i
          store(fonts, font.family_name, flags.anybits?(1) ? 700 : 400, flags.anybits?(2), nil,
                logical.split.map { |chunk| offsets.fetch(chunk) }, :emf_plus_font)
        end
      end
      private_class_method :add_plus
    end
  end
end
