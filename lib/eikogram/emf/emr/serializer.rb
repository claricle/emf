# frozen_string_literal: true

module Eikogram
  module Emf
    module Emr
      # Writes an EMF metafile model back to bytes.
      #
      # By default the header is written from its stored wire values. With
      # `canonical: true` the derived header fields are recomputed from what is
      # written (docs/canonical-serialization.adoc, "Header fields recomputed"):
      # nSize, nBytes, nRecords, nHandles and nDescription/offDescription. Opaque
      # header bytes (gaps, pixel format data, any extension tail) stay verbatim.
      #
      # Canonical output also writes the header sReserved and the alignment
      # padding and reserved fields of the typed records in PADDED_DATA and
      # RESERVED_FIELDS as zero ("Padding and reserved bytes"). Each span that
      # held non-zero bytes is reported as a Normalized warning in the
      # `diagnostics:` array when one is given. Raw records (unknown types, or
      # bodies that failed to parse) stay verbatim.
      module Serializer
        # A padding or reserved span that held non-zero bytes and was written as
        # zero. `offset` is the span's byte offset in the canonical output;
        # `record_index` counts the header as 0.
        Normalized = Struct.new(:kind, :severity, :offset, :byte_length, :record_index, :record_type, :field,
                                keyword_init: true) do
          def message
            format("%<field>s of %<type>s (record %<index>d) at byte %<offset>d was non-zero; written as zero",
                   field: field, type: record_type, index: record_index, offset: offset)
          end
        end
        CANONICAL_NORMALIZED = :canonical_normalized

        # Records whose body is a length-prefixed byte array padded to 4 bytes:
        # type => [offsets of the uint32 lengths summed, offset of the data]
        # (EMR_COMMENT, EMR_GLSRECORD, EMR_GLSBOUNDEDRECORD, EMR_DRAWESCAPE,
        # EMR_EXTESCAPE, EMR_NAMEDESCAPE, EMR_SETICMPROFILEA, EMR_SETICMPROFILEW).
        PADDED_DATA = Ractor.make_shareable({
                                              70 => [[8], 12], 102 => [[8], 12], 103 => [[24], 28], 105 => [[12], 16], 106 => [[12], 16],
                                              110 => [[12, 16], 20], 112 => [[12, 16], 20], 113 => [[12, 16], 20]
                                            })
        # Reserved fields at a fixed offset: type => [[name, offset, length]]
        # (EMR_COLORCORRECTPALETTE nReserved). EMR_SETLINKEDUFIS Reserved follows
        # its uNumLinkedUFI 8-byte entries (#reserved_spans).
        RESERVED_FIELDS = { 111 => [["nReserved", 20, 4].freeze].freeze }.freeze
        SET_LINKED_UFIS = 119
        S_RESERVED = ["sReserved", 58, 2].freeze # header sReserved (uint16)
        ZERO = "\0".b.freeze

        # Record types whose body names an object-table index, and the byte offset
        # of that index in the record (MS-EMF 2.3.7, 2.3.8; EMR_FILLRGN and
        # EMR_FRAMERGN put ihBrush after Bounds and RgnDataSize).
        INDEX_AFTER_RECORD_HEAD = [37, 38, 39, 40, 48, 49, 50, 51, 82, 93, 94, 95, 99, 100, 101, 111, 122].freeze
        OBJECT_INDEX_AT = INDEX_AFTER_RECORD_HEAD.to_h { |type| [type, 8] }.merge(71 => 28, 72 => 28).freeze
        STOCK_OBJECT = 0x80000000 # stock objects live outside the metafile's object table (MS-EMF 2.1.31)
        MAX_HANDLES = 0xFFFF # nHandles is a uint16
        FIXED_HEADER = 88
        EXTENSION1_END = 100 # cbPixelFormat, offPixelFormat and bOpenGL end here (MS-EMF 2.3.4.2)
        EXTENSION2_END = 108 # szlMicrometers ends here
        # Byte offsets of the recomputed fields in the EMR_HEADER record.
        N_SIZE = 4
        N_BYTES = 48
        N_RECORDS = 52
        N_HANDLES = 56
        N_DESCRIPTION = 60 # followed by offDescription at 64
        OFF_PIXEL_FORMAT = 92

        module_function

        # `diagnostics:` (an Array) collects the Normalized warnings of a
        # canonical call; the default path normalizes nothing and adds none.
        def call(metafile, canonical: false, diagnostics: nil)
          # The header is written from a BinData wire, so EMF serialization is the
          # main Ractor's (WMF serialization builds no wire and runs in any Ractor).
          Eikogram::Emf.require_main_ractor!("EMF serialization")

          return canonical_bytes(metafile, diagnostics || []) if canonical

          bytes = String.new(encoding: Encoding::BINARY)
          bytes << metafile.header.to_wire.to_binary_s
          metafile.records.each { |record| append_record(record, bytes) }
          bytes << metafile.trailing
          bytes
        end

        def append_record(record, out)
          unless record.is_a?(Model::Emr::Records::WireAdapter)
            raise SerializeError, "cannot serialize #{record.class} (TODO 10 lands domain to_wire)"
          end

          record.append_to(out)
        end

        def canonical_bytes(metafile, diagnostics)
          body = String.new(encoding: Encoding::BINARY)
          highest = 0
          found = []
          metafile.records.each_with_index do |record, index|
            start = body.bytesize
            append_record(record, body)
            highest = [highest, object_index(body, start)].max
            normalize_record(body, start, index + 1, found) unless record.wire_class == Binary::Records::Raw
          end
          counts = { records: metafile.records.size + 1, body_bytes: body.bytesize, handles: highest + 1 }
          header = canonical_header(metafile.header, **counts)
          clear_span(header, 0, 0, S_RESERVED, diagnostics)
          found.each { |span| span.offset += header.bytesize }
          diagnostics.concat(found)
          header << body << metafile.trailing
        end

        # Zeroes the padding and reserved spans of the record at `start` in
        # `out`, adding a Normalized (offset within `out`) for each span that
        # held non-zero bytes.
        def normalize_record(out, start, index, found)
          type, size = out.unpack("V2", offset: start)
          return unless size && out.bytesize - start >= size

          (padding_spans(out, start, type, size) + reserved_spans(out, start, type, size)).each do |span|
            clear_span(out, start, index, span, found)
          end
        end

        # The bytes after a length-prefixed data array up to the next multiple
        # of 4, when they lie inside the record. Bytes past that are not
        # alignment padding and stay verbatim.
        def padding_spans(out, start, type, size)
          lengths_at, data_at = PADDED_DATA[type]
          return [] unless lengths_at && size >= data_at

          data_end = data_at + lengths_at.sum { |at| out.unpack1("V", offset: start + at) }
          pad = -data_end % 4
          pad.positive? && data_end + pad <= size ? [["padding", data_end, pad]] : []
        end

        def reserved_spans(out, start, type, size)
          spans = RESERVED_FIELDS.fetch(type, []).select { |_, at, length| at + length <= size }
          return spans unless type == SET_LINKED_UFIS && size >= 12

          at = 12 + (out.unpack1("V", offset: start + 8) * 8)
          at + 8 <= size ? spans + [["Reserved", at, 8]] : spans
        end

        def clear_span(bytes, start, index, (field, at, length), found)
          position = start + at
          return if bytes.byteslice(position, length).count(ZERO) == length

          bytes[position, length] = ZERO * length
          found << Normalized.new(kind: CANONICAL_NORMALIZED, severity: :warning, offset: position, byte_length: length,
                                  record_index: index, record_type: record_type(bytes.unpack1("V", offset: start)),
                                  field: field)
        end

        def record_type(code)
          Model::Diagnostic::TYPE_NAMES.fetch(code) { format("UNKNOWN(0x%08X)", code) }
        end

        # The object-table index the record starting at `start` in `out` names, or
        # 0 when it names none (or a stock object, or the body is too short).
        def object_index(out, start)
          at = OBJECT_INDEX_AT[out.unpack1("V", offset: start)]
          return 0 unless at && out.bytesize - start >= at + 4

          index = out.unpack1("V", offset: start + at)
          index >= STOCK_OBJECT ? 0 : index
        end

        # nBytes counts the header and the records through EMR_EOF; the bytes
        # after EMR_EOF (Metafile#trailing) are kept but are not part of it.
        def canonical_header(header, records:, body_bytes:, handles:)
          raise SerializeError, "object index #{handles - 1} does not fit header nHandles (uint16)" if handles > MAX_HANDLES

          bytes, n_description, off_description = with_description(header, header.record_bytes.b)
          bytes[N_SIZE, 4] = [bytes.bytesize].pack("V")
          bytes[N_BYTES, 4] = [bytes.bytesize + body_bytes].pack("V")
          bytes[N_RECORDS, 4] = [records].pack("V")
          bytes[N_HANDLES, 2] = [handles].pack("v")
          bytes[N_DESCRIPTION, 8] = [n_description, off_description].pack("V2")
          bytes
        end

        # The header record bytes with the model's description in place, and the
        # nDescription/offDescription that describe it. An unedited description is
        # left where it is; an edited one replaces the stored bytes (or is appended
        # when none was stored) and the record is zero-padded to 4 bytes.
        def with_description(header, bytes)
          offset, length = stored_description(header)
          text = header.description
          return [bytes, offset ? length / 2 : 0, offset || 0] if text == Model::Emr::Header.from_wire(header.to_wire).description

          encoded = encode_description(text)
          if offset
            bytes = bytes.byteslice(0, offset) + encoded + bytes.byteslice((offset + length)..)
            shift_pixel_format(header, bytes, offset, length, encoded.bytesize - length)
          else
            bytes << ("\0".b * (-bytes.bytesize % 4))
            offset = bytes.bytesize
            bytes << encoded
          end
          bytes << ("\0".b * (-bytes.bytesize % 4))
          bytes << ("\0".b * (parseable_size(bytes.bytesize) - bytes.bytesize))
          encoded.empty? ? [bytes, 0, 0] : [bytes, encoded.bytesize / 2, offset]
        end

        # A header record size the parser accepts: an nSize above 88 implies the
        # pixel format fields (ending at 100) and one above 100 szlMicrometers
        # (ending at 108), so 89..99 and 101..107 are rounded up to 100 and 108.
        def parseable_size(size)
          return EXTENSION1_END if size > FIXED_HEADER && size < EXTENSION1_END
          return EXTENSION2_END if size > EXTENSION1_END && size < EXTENSION2_END

          size
        end

        # [offDescription, byte length] of a description stored after the fixed
        # header fields, or nil when there is none.
        def stored_description(header)
          stored = header.description_bytes
          offset = header.off_description.to_i
          return unless stored && offset >= FIXED_HEADER

          [offset, stored.bytesize]
        end

        # UTF-16LE with a NUL terminator, NUL-padded to a multiple of 4 bytes.
        def encode_description(text)
          return "".b if text.nil? || text.empty?

          encoded = "#{text}\0".encode(Encoding::UTF_16LE).b
          encoded << "\0\0".b unless (encoded.bytesize % 4).zero?
          encoded
        end

        # Moves offPixelFormat by `delta` when the pixel format data sits after
        # the replaced description and the field itself is not description bytes.
        def shift_pixel_format(header, bytes, offset, length, delta)
          return unless offset >= EXTENSION1_END && header.n_size.to_i > FIXED_HEADER && header.cb_pixel_format.to_i.positive?

          pixel_format = header.off_pixel_format.to_i
          bytes[OFF_PIXEL_FORMAT, 4] = [pixel_format + delta].pack("V") if pixel_format >= offset + length
        end
      end
    end
  end
end
