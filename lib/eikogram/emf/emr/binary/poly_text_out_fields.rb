# frozen_string_literal: true

require "bindata"
require "eikogram/emf/binary/types"
require "eikogram/emf/emr/binary/bounded_fields"

module Eikogram
  module Emf
    module Emr
      module Binary
        # MS-EMF 2.2.5 EmrText as EMR_POLYTEXTOUTA/W carry it: offString and
        # offDx are byte offsets from the start of the record, and the rcl
        # rectangle is present unless ETO_NO_RECT is set in options.
        class EmrText < BinData::Record
          # Class-level accessors keep entries free of singleton methods, so a
          # record holding them survives Marshal.
          prepend Eikogram::Emf::Binary::ClassFieldAccessors

          endian :little
          point_l :ptl_reference
          uint32 :n_chars
          uint32 :off_string
          uint32 :options
          rectl :rcl, onlyif: :rectangle?
          uint32 :off_dx

          def rectangle?
            options.nobits?(PolyTextOutFields::ETO_NO_RECT)
          end
        end

        # The typed layout of EMR_POLYTEXTOUTA/W (MS-EMF 2.3.5.32/.33): rclBounds,
        # iGraphicsMode, exScale, eyScale, cStrings, then cStrings EmrText
        # descriptors. The strings and Dx arrays the descriptors point at stay in
        # `trailing`, so the record writes back its exact bytes. A body too short
        # for a field keeps that field and every later one absent, with the bytes
        # in `trailing` (see BoundedFields). Including classes define #char_size
        # and #decode_text.
        module PolyTextOutFields
          ETO_NO_RECT = 0x100
          ETO_PDY = 0x2000
          TABLE_START = 40

          def self.included(base)
            base.include(BoundedFields)
            base.class_eval do
              bounded :string, :bounds, ends: 24, length: 16
              bounded :uint32, :i_graphics_mode, ends: 28
              bounded :float32_le, :ex_scale, ends: 32, read_only: true
              bounded :float32_le, :ey_scale, ends: 36, read_only: true
              bounded :uint32, :c_strings, ends: TABLE_START, read_only: true
              bounded :array, :a_emr_text, type: :emr_text, initial_length: :c_strings,
                                           ends: -> { @text_table_end || Float::INFINITY }, read_only: true
              rest :trailing
            end
          end

          # Record offset where the descriptor table of `bytes` (a whole record)
          # ends, or nil when the declared descriptors do not fit.
          def self.table_end(bytes)
            return if bytes.bytesize < TABLE_START

            count = bytes.byteslice(36, 4).unpack1("V")
            return if count > (bytes.bytesize - TABLE_START) / 24

            offset = TABLE_START
            count.times do
              return nil if offset + 24 > bytes.bytesize

              offset += bytes.byteslice(offset + 16, 4).unpack1("V").anybits?(ETO_NO_RECT) ? 24 : 40
            end
            offset <= bytes.bytesize ? offset : nil
          end

          # The descriptor table's extent depends on each entry's options, so it
          # is measured from the record bytes before BinData reads the fields.
          def read(io, &)
            bytes = io.is_a?(String) ? io : io.read
            @text_table_end = PolyTextOutFields.table_end(bytes.b)
            @text_table = nil
            super(bytes, &)
          end

          def assign(val)
            @text_table = nil
            super
          end

          # Raw string bytes of entry `index` (nChars characters at offString).
          def text_bytes(index)
            read_span(*text_span(index))
          end

          def set_text_bytes(index, value)
            replace_span(*text_span(index), value)
          end

          # The string of entry `index` as UTF-8.
          def text(index)
            decode_text(text_bytes(index))
          end

          # Dx bytes of entry `index`, or nil when offDx is 0.
          def dx_bytes(index)
            span = dx_span(index)
            read_span(*span) if span
          end

          def set_dx_bytes(index, value)
            span = dx_span(index)
            raise ArgumentError, "text entry has no spacing buffer" unless span

            replace_span(*span, value)
          end

          # The entry's rcl rectangle bytes, or nil under ETO_NO_RECT.
          def entry_bounds(index)
            span = entry_bounds_span(index)
            read_span(*span) if span
          end

          def set_entry_bounds(index, value)
            span = entry_bounds_span(index)
            raise ArgumentError, "text entry has no bounds rectangle" unless span

            replace_span(*span, value)
          end

          private

          # The descriptors, the record offset of each, and where the table ends
          # (the start of `trailing`). Taken once per read: a snapshot of the
          # descriptor array costs as much as the array, and each string access
          # needs it. The descriptors are read-only, so only read and assign
          # change them.
          def text_table
            @text_table ||= begin
              entries = a_emr_text
              offset = TABLE_START
              offsets = entries.map do |item|
                offset.tap { offset += item[:options].anybits?(ETO_NO_RECT) ? 24 : 40 }
              end
              [entries, offsets, offset].freeze
            end
          end

          def text_entry(index)
            entries = text_table[0]
            raise ArgumentError, "invalid text entry index" unless index.is_a?(Integer) && index >= 0 && index < entries.size

            entries[index]
          end

          def entry_offset(index)
            text_table[1][index]
          end

          def table_end
            text_table[2]
          end

          def text_span(index)
            item = text_entry(index)
            buffer_span(item[:off_string], item[:n_chars] * char_size, char_size)
          end

          def dx_span(index)
            item = text_entry(index)
            return if item[:off_dx].zero?

            width = item[:options].anybits?(ETO_PDY) ? 8 : 4
            buffer_span(item[:off_dx], item[:n_chars] * width, 4)
          end

          def entry_bounds_span(index)
            [entry_offset(index) + 20, 16] if text_entry(index)[:options].nobits?(ETO_NO_RECT)
          end

          # A string or Dx buffer must lie after the descriptor table and inside
          # the record, so inside `trailing`; offsets are record relative.
          def buffer_span(offset, length, alignment)
            return [0, 0] if length.zero?
            raise ArgumentError, "misaligned text entry buffer" unless (offset % alignment).zero?

            size = table_end + trailing.num_bytes
            raise ArgumentError, "invalid text entry buffer span" if offset < table_end || offset > size || length > size - offset

            [offset, length]
          end

          # Spans in `trailing` are sliced from it alone; writing out the whole
          # record would cost as much as the descriptor table per string.
          def read_span(offset, length)
            return to_binary_s.byteslice(offset, length).b if offset < table_end

            trailing.snapshot.byteslice(offset - table_end, length).b
          end

          def replace_span(offset, length, value)
            unless value.is_a?(String) && value.bytesize == length
              raise ArgumentError, "poly text output value must be a String of #{length} bytes"
            end

            bytes = to_binary_s.b
            bytes[offset, length] = value.b
            self.body = bytes.byteslice(8..)
          end
        end
      end
    end
  end
end
