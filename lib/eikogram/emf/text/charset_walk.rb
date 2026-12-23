# frozen_string_literal: true

require "eikogram/emf/text/ansi"

module Eikogram
  module Emf
    module Text
      # Gives each ANSI text record (EMR_EXTTEXTOUTA, META_TEXTOUT,
      # META_EXTTEXTOUT) the lfCharSet of the font selected when it is drawn, by
      # following the object table: font creation, SelectObject, DeleteObject and
      # SaveDC/RestoreDC. Records are not changed; their own +text+ stays as it is.
      #
      #   Eikogram::Emf::Text::CharsetWalk.call(metafile).each do |entry|
      #     entry.record       # the text record
      #     entry.charset      # lfCharSet, or nil when no font is selected
      #     entry.result       # Eikogram::Emf::Text::Ansi::Result (UTF-8 string, diagnostics)
      #   end
      module CharsetWalk
        Entry = Struct.new(:record, :charset, :result, keyword_init: true)

        # Stock fonts selected by index with the high bit set (MS-EMF 2.1.31).
        # OEM_FIXED_FONT uses the OEM charset; the others are ANSI.
        STOCK_FLAG = 0x8000_0000
        STOCK_FONTS = { 10 => 255, 11 => 0, 12 => 0, 13 => 0, 14 => 1, 16 => 0, 17 => 1 }.freeze

        EMR_SAVEDC = 33
        EMR_RESTOREDC = 34
        EMR_SELECTOBJECT = 37
        EMR_DELETEOBJECT = 40
        EMR_CREATEFONTINDIRECTW = 82
        EMR_EXTTEXTOUTA = 83

        META_SAVEDC = 0x001E
        META_RESTOREDC = 0x0127
        META_SELECTOBJECT = 0x012D
        META_DELETEOBJECT = 0x01F0
        META_TEXTOUT = 0x0521
        META_EXTTEXTOUT = 0x0A32
        META_CREATEFONTINDIRECT = 0x02FB
        # Every WMF record that takes a slot in the object table (MS-WMF 3.1.4.1).
        META_CREATE_OBJECT = [0x00F7, 0x01F9, 0x0142, 0x02FA, META_CREATEFONTINDIRECT, 0x02FC, 0x06FF].freeze

        # Selected font charset plus the SaveDC stack and object table.
        class State
          attr_reader :objects
          attr_accessor :selected

          def initialize
            @objects = {}
            @selected = nil
            @saved = []
          end

          def save = @saved.push(@selected)

          def delete(index) = @objects.delete(index)

          # Negative: pop that many levels; positive: back to that save level.
          def restore(level)
            return unless level

            depth = level.negative? ? @saved.size + level : level - 1
            return unless depth.between?(0, @saved.size - 1)

            @selected = @saved[depth]
            @saved.slice!(depth..)
          end
        end

        module_function

        def call(metafile)
          state = State.new
          entries = metafile.records.filter_map do |record|
            wmf?(record) ? wmf_step(state, record) : emf_step(state, record)
          end
          entries.each(&:freeze).freeze
        end

        def wmf?(record)
          record.is_a?(Model::Wmf::Records::Record)
        end
        private_class_method :wmf?

        def emf_step(state, record)
          wire = record.wire if record.respond_to?(:wire)
          case record.type_id
          when EMR_CREATEFONTINDIRECTW then emf_create_font(state, wire)
          when EMR_SELECTOBJECT then emf_select(state, field(wire, :ih_object))
          when EMR_DELETEOBJECT then state.delete(field(wire, :ih_object))
          when EMR_SAVEDC then state.save
          when EMR_RESTOREDC then state.restore(field(wire, :saved_dc))
          when EMR_EXTTEXTOUTA then return emf_text(state, record, wire)
          end
          nil
        end
        private_class_method :emf_step

        # An integer field, or nil when the record was recovered as Raw.
        def field(source, name)
          source.public_send(name).to_i if source.respond_to?(name)
        end
        private_class_method :field

        def emf_create_font(state, wire)
          # Recovery keeps the type ID even when the wire is Raw.
          return unless wire.is_a?(Emr::Binary::Records::CreateFontIndirectW)

          font = wire.elw
          font = font.log_font if font.respond_to?(:log_font)
          state.objects[wire.ih_object.to_i] = font.char_set.to_i
        end
        private_class_method :emf_create_font

        def emf_select(state, index)
          return unless index

          if index.anybits?(STOCK_FLAG)
            charset = STOCK_FONTS[index & ~STOCK_FLAG]
            state.selected = charset if charset
          elsif state.objects.key?(index)
            state.selected = state.objects[index]
          end
        end
        private_class_method :emf_select

        def emf_text(state, record, wire)
          return unless wire.is_a?(Emr::Binary::Records::ExtTextOutA)

          entry(record, wire.string_bytes || "".b, state.selected)
        end
        private_class_method :emf_text

        def wmf_step(state, record)
          case record.type_id
          when *META_CREATE_OBJECT then wmf_create(state, record)
          when META_SELECTOBJECT then wmf_select(state, field(record, :object_index))
          when META_DELETEOBJECT then state.delete(field(record, :object_index))
          when META_SAVEDC then state.save
          when META_RESTOREDC then state.restore(field(record, :saved_dc))
          when META_TEXTOUT, META_EXTTEXTOUT
            return entry(record, record.text, state.selected) if record.respond_to?(:text)
          end
          nil
        end
        private_class_method :wmf_step

        # WMF objects take the lowest free slot; non-font objects hold :other so
        # selecting them leaves the font selection alone.
        def wmf_create(state, record)
          slot = (0..state.objects.size).find { |index| !state.objects.key?(index) }
          font = record.is_a?(Model::Wmf::Records::CreateFontIndirect)
          state.objects[slot] = font ? record.char_set.to_i : :other
        end
        private_class_method :wmf_create

        def wmf_select(state, index)
          charset = state.objects[index]
          state.selected = charset if charset.is_a?(Integer)
        end
        private_class_method :wmf_select

        def entry(record, bytes, charset)
          Entry.new(record: record, charset: charset, result: Ansi.decode(bytes, charset))
        end
        private_class_method :entry
      end
    end
  end
end
