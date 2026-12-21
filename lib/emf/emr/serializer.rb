# frozen_string_literal: true

module Emf
  module Emr
    # Writes an EMF metafile model back to bytes.
    #
    # By default the header is written from its stored wire values. With
    # `canonical: true` the derived header fields are recomputed from what is
    # written (docs/canonical-serialization.adoc, "Header fields recomputed"):
    # nSize, nBytes, nRecords, nHandles and nDescription/offDescription, and the
    # reserved and alignment-padding bytes of typed records (PADDED_TYPES) and
    # the header's sReserved are written as zero. Opaque header bytes (gaps,
    # pixel format data, any extension tail) and raw/unknown records stay verbatim.
    module Serializer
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
      S_RESERVED = 58
      # Records whose layout has reserved or alignment-padding bytes the spec
      # says are ignored (MS-EMF 2.2.x). Types absent here are written as read.
      EXT_CREATE_FONT_SIZE = 332 # EMR_EXTCREATEFONTINDIRECTW holding a LOGFONT_PANOSE
      FIXED_PADDING = {
        104 => [[35, 1]].freeze, # EMR_PIXELFORMAT: PIXELFORMATDESCRIPTOR.bReserved
        111 => [[20, 4]].freeze  # EMR_COLORCORRECTPALETTE: nReserved
      }.freeze
      EXT_TEXT_OUT = { 83 => 1, 84 => 2 }.freeze # EMR_EXTTEXTOUTA/W: bytes per character
      PADDED_TYPES = FIXED_PADDING.keys.concat([82], EXT_TEXT_OUT.keys).to_h { |type| [type, true] }.freeze

      module_function

      def call(metafile, canonical: false)
        return canonical_bytes(metafile) if canonical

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

      def canonical_bytes(metafile)
        body = String.new(encoding: Encoding::BINARY)
        highest = 0
        metafile.records.each do |record|
          start = body.bytesize
          append_record(record, body)
          zero_padding(record, body, start)
          highest = [highest, object_index(body, start)].max
        end
        counts = { records: metafile.records.size + 1, body_bytes: body.bytesize, handles: highest + 1 }
        canonical_header(metafile.header, **counts) << body << metafile.trailing
      end

      # Zeroes the padding and reserved bytes of a typed record just written at
      # `start`. A record kept as Raw (unknown type, or a body that did not
      # parse) is verbatim: its bytes are never normalized.
      def zero_padding(record, out, start)
        return if record.wire_class <= Binary::Records::Raw

        type = out.unpack1("V", offset: start)
        return unless PADDED_TYPES.key?(type)

        padding_ranges(type, out, start, out.bytesize - start).each do |at, length|
          out[start + at, length] = "\0".b * length
        end
      end

      # [offset, length] pairs, relative to the record at `base` of `data`
      # (`n_size` bytes long), of its padding and reserved bytes.
      def padding_ranges(type, data, base, n_size)
        return [] unless PADDED_TYPES.key?(type)

        ranges = if type == 82
                   n_size == EXT_CREATE_FONT_SIZE ? [[308, 4], [330, 2]] : [] # LOGFONT_PANOSE Reserved, Padding
                 elsif (width = EXT_TEXT_OUT[type])
                   text_padding(data, base, n_size, width)
                 else
                   FIXED_PADDING.fetch(type)
                 end
        ranges.select { |at, length| at + length <= n_size }
      end

      # Diagnostics for the padding and reserved bytes that canonical output
      # (`canonical: true`) writes as zero but `data` holds non-zero: the
      # header's sReserved and the typed records listed in PADDED_TYPES. One per
      # header or record; the default serializer keeps the bytes, so the
      # disposition is :preserved_raw with kind :nonzero_padding. A Raw record is
      # verbatim and never reported. Record index 0 is the header.
      def padding_diagnostics(header, records, data)
        found = []
        found << padding_diagnostic(0, 1, 0) if header.s_reserved.to_i != 0
        records.each_with_index do |record, index|
          offset = record.offset
          next unless offset && offset + 8 <= data.bytesize

          type = data.unpack1("V", offset: offset)
          next unless PADDED_TYPES.key?(type) && !(record.wire_class <= Binary::Records::Raw)

          found << padding_diagnostic(index + 1, type, offset) if nonzero_padding?(type, data, offset)
        end
        found
      end

      def nonzero_padding?(type, data, offset)
        n_size = [data.unpack1("V", offset: offset + 4), data.bytesize - offset].min
        padding_ranges(type, data, offset, n_size).any? do |at, length|
          data.byteslice(offset + at, length).count("\0") != length
        end
      end

      def padding_diagnostic(record_index, type, offset)
        Model::Diagnostic.new(record_index: record_index, record_code: type, byte_offset: offset,
                              disposition: :preserved_raw, kind: Model::Diagnostic::NONZERO_PADDING)
      end

      # The bytes after an EMR_EXTTEXTOUT string up to the next 4-byte boundary.
      # Left alone when they would run into the Dx array or out of the record.
      def text_padding(data, base, n_size, width)
        return [] if n_size < 60

        count = data.unpack1("V", offset: base + 44)
        off_string = data.unpack1("V", offset: base + 48)
        return [] if count.zero? || off_string.zero?

        string_end = off_string + (count * width)
        pad_end = (string_end + 3) & ~3
        dx_at = data.unpack1("V", offset: base + 52).anybits?(0x100) ? 56 : 72
        off_dx = n_size >= dx_at + 4 ? data.unpack1("V", offset: base + dx_at) : 0
        pad_end = [pad_end, off_dx].min if off_dx > string_end
        return [] if pad_end <= string_end || pad_end > n_size || off_dx.between?(off_string, string_end - 1)

        [[string_end, pad_end - string_end]]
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
        bytes[S_RESERVED, 2] = "\0\0".b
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
