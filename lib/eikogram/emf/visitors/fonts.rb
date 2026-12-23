# frozen_string_literal: true

require "eikogram/emf/text/utf16"

module Eikogram
  module Emf
    module Visitors
      # Lists the fonts a metafile declares and where each one is created and used,
      # for font embedding and substitution checks. Covers WMF CreateFontIndirect,
      # EMF CreateFontIndirectW and EMF+ Font objects.
      #
      # Each Entry holds the face name, `height` (the LOGFONT height, nil for EMF+),
      # `em_size` (the absolute LOGFONT height in logical units, or the EMF+ em size),
      # weight, italic, charset (nil for EMF+, which has none), the `source` kind of
      # the creating record, and two lists of 1-based record indexes: `created` (the
      # records that define the font) and `used` (the records that select it for
      # drawing: SelectObject for WMF and EMF, DrawString and DrawDriverString for
      # EMF+). EMF+ indexes count records of the EMF+ stream, not of the metafile.
      # A font defined again with the same attributes joins the same entry.
      #
      # WMF face names keep their charset-dependent bytes; Unicode names are UTF-8.
      class Fonts # rubocop:disable Metrics/ClassLength -- one walker per format, kept together
        Entry = Struct.new(:face_name, :height, :em_size, :weight, :italic, :charset, :source, :created, :used,
                           keyword_init: true)

        EMR_CREATE_FONT_INDIRECT_W = 82
        EMR_SELECT_OBJECT = 37
        EMR_DELETE_OBJECT = 40
        PLUS_TEXT_TYPES = [0x401C, 0x4036].freeze
        WMF_STOCK_FLAG = 0x8000
        W = Eikogram::Emf::Model::Wmf::Records
        WMF_CREATORS = [W::CreatePenIndirect, W::CreateBrushIndirect, W::CreatePatternBrush, W::DibCreatePatternBrush,
                        W::CreateFontIndirect, W::CreatePalette, W::CreateRegion].freeze

        def initialize
          @entries = {}
        end

        def entries
          @entries.values
        end

        def visit_all(metafile)
          @entries = {}
          if metafile.format == :wmf
            walk_wmf(metafile.records)
          else
            walk_emr(metafile.records)
            walk_plus(metafile.emf_plus_stream) if metafile.emf_plus_stream
          end
          self
        end

        # With utf8: true, face names are converted to UTF-8 so the result can be
        # serialized as JSON; otherwise WMF names keep their charset bytes.
        def to_h(utf8: false)
          entries.map do |entry|
            hash = entry.to_h
            hash[:face_name] = display_name(entry.face_name) if utf8
            hash
          end
        end

        def to_s
          return "No fonts" if @entries.empty?

          entries.map { |entry| describe(entry) }.join("\n")
        end

        private

        def describe(entry)
          size = entry.em_size
          charset = entry.charset.nil? ? "-" : entry.charset
          "#{display_name(entry.face_name).inspect} size=#{size} weight=#{entry.weight} italic=#{entry.italic} " \
            "charset=#{charset} source=#{entry.source} created=#{entry.created.inspect} used=#{entry.used.inspect}"
        end

        def display_name(name)
          return name if name.encoding == Encoding::UTF_8

          name.dup.force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
        end

        def entry_for(name, height, em_size, weight, italic, charset, source)
          key = [name, height, em_size, weight, italic, charset, source]
          @entries[key] ||= Entry.new(face_name: name, height: height, em_size: em_size, weight: weight, italic: italic,
                                      charset: charset, source: source, created: [], used: [])
        end

        def gdi_entry(name, font, source)
          height = font.height.to_i
          entry_for(name, height, height.abs, font.weight.to_i, !font.italic.to_i.zero?, font.char_set.to_i, source)
        end

        # WMF: a created object takes the lowest free index; DeleteObject frees it.
        def walk_wmf(records)
          slots = []
          records.each_with_index do |record, position|
            index = position + 1
            if WMF_CREATORS.any? { |klass| record.is_a?(klass) }
              slot = slots.index(nil) || slots.size
              slots[slot] = wmf_object(record, index)
            elsif record.is_a?(W::SelectObject)
              slots[record.object_index.to_i]&.then { |entry| entry.is_a?(Entry) && (entry.used << index) }
            elsif record.is_a?(W::DeleteObject)
              slots[record.object_index.to_i] = nil unless record.object_index.to_i.anybits?(WMF_STOCK_FLAG)
            end
          end
        end

        def wmf_object(record, index)
          return :other unless record.is_a?(W::CreateFontIndirect)

          name = record.face_name.split("\0", 2).first || "".b
          entry = gdi_entry(name, record, :wmf_create_font_indirect)
          entry.created << index
          entry
        end

        def walk_emr(records)
          handles = {}
          records.each_with_index do |record, position|
            index = position + 1
            wire = record.wire if record.respond_to?(:wire)
            emr_step(record.type_id, wire, index, handles)
          end
        end

        def emr_step(type_id, wire, index, handles)
          if type_id == EMR_CREATE_FONT_INDIRECT_W
            handles[wire.ih_object.to_i] = emr_font(wire, index) if wire.is_a?(Emr::Binary::Records::CreateFontIndirectW)
          elsif !wire.respond_to?(:ih_object)
            nil
          elsif type_id == EMR_SELECT_OBJECT
            handles[wire.ih_object.to_i]&.used&.push(index)
          elsif type_id == EMR_DELETE_OBJECT
            handles.delete(wire.ih_object.to_i)
          end
        end

        def emr_font(wire, index)
          font = wire.elw
          font = font.log_font if font.respond_to?(:log_font)
          units = font.facename.to_a.take_while { |unit| !unit.zero? }
          entry = gdi_entry(Text::Utf16.decode(units.pack("v*")).string, font, :emr_create_font_indirect_w)
          entry.created << index
          entry
        end

        def walk_plus(stream)
          records = stream.records.map(&:record)
          positions = records.each_with_index.to_h { |record, position| [record, position + 1] }.compare_by_identity
          fonts = {}
          EmfPlus::ObjectChain.call(records).each do |item|
            if item.is_a?(EmfPlus::ObjectChain::LogicalObject)
              fonts[item.emf_object_id] = plus_font(item, positions) if item.object_type == EmfPlus::Objects::FONT
            elsif plus_text?(item)
              fonts[item.flags & 0x00FF]&.used&.push(positions.fetch(item))
            end
          end
        end

        def plus_font(logical, positions)
          font = logical.body
          flags = font.style_flags.to_i
          # A malformed float32 can be NaN or infinite; report no size instead of one JSON cannot hold.
          em_size = font.em_size.to_f
          em_size = nil unless em_size.finite?
          entry = entry_for(font.family_name, nil, em_size, flags.anybits?(1) ? 700 : 400, flags.anybits?(2), nil,
                            :emf_plus_font)
          entry.created.concat(logical.split.map { |chunk| positions.fetch(chunk) })
          entry
        end

        def plus_text?(record)
          case record
          when EmfPlus::Records::DrawString, EmfPlus::Records::DrawDriverString then true
          when EmfPlus::Records::Unknown then PLUS_TEXT_TYPES.include?(record.type)
          else false
          end
        end
      end
    end
  end
end
