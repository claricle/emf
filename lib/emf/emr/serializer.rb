# frozen_string_literal: true

module Emf
  module Emr
    module Serializer
      module_function

      def call(metafile)
        bytes = String.new(encoding: Encoding::BINARY)
        bytes << metafile.header.to_wire.to_binary_s
        metafile.records.each do |record|
          unless record.is_a?(Model::Emr::Records::WireAdapter)
            raise SerializeError, "cannot serialize #{record.class} (TODO 10 lands domain to_wire)"
          end

          record.append_to(bytes)
        end
        bytes << metafile.trailing
        bytes
      end

      # These records select or create an object. The index is their first
      # parameter. Stock objects have the high bit set and use no table slot.
      OBJECT_INDEX_RECORDS = [37, 38, 39, 48, 49, 82, 93, 94, 95, 99, 100, 122].freeze

      # Contiguous variable payloads whose byte lengths are declared in the record.
      PAYLOAD_LENGTHS = {
        102 => [12, 8],          # GLSRECORD
        103 => [28, 24],         # GLSBOUNDEDRECORD
        105 => [16, 12],         # DRAWESCAPE
        106 => [16, 12],         # EXTESCAPE
        110 => [20, 12, 16],     # NAMEDESCAPE
        112 => [20, 12, 16],     # SETICMPROFILEA
        113 => [20, 12, 16],     # SETICMPROFILEW
        121 => [24, 16, 20],     # COLORMATCHTOTARGETW
        122 => [608, 604]        # CREATECOLORSPACEW
      }.freeze
      COLORREF_OFFSETS = { 15 => 16, 24 => 8, 25 => 8, 38 => 24, 39 => 16, 53 => 16, 95 => 40 }.freeze

      def canonical(metafile)
        count = metafile.records.length + 1
        raise SerializeError, "EMF record limit exceeded" if count > ResourceLimits::EmfRecords::MAX_RECORDS

        header = canonical_header(metafile.header)
        check_size(header.bytesize + metafile.trailing.bytesize)
        highest_index = 0
        metafile.records.each do |record|
          bytes = canonical_record(record)
          if record.wire_class != Binary::Records::Raw && OBJECT_INDEX_RECORDS.include?(record.type_id)
            index = bytes.unpack1("V", offset: 8)
            highest_index = [index, highest_index].max if index && index < 0x80000000
          end
          check_size(header.bytesize + bytes.bytesize + metafile.trailing.bytesize)
          header << bytes
        end
        raise SerializeError, "EMF object table size exceeds nHandles" if highest_index >= 0xffff

        header << metafile.trailing
        header[48, 12] = [header.bytesize, count, highest_index + 1, 0].pack("VVvv")
        header
      end

      def check_size(size)
        raise SerializeError, "EMF output too large" if size > Parser::MAX_INPUT_BYTES
      end

      def canonical_header(header)
        bytes = header.record_bytes
        # The public description accessor also decodes parsed wire bytes.
        # Only a construction-time override should trigger re-encoding.
        explicit = header.instance_variable_get(:@description)
        if explicit
          bytes = header_with_explicit_description(header, bytes, explicit)
        else
          description = header.description_bytes
          bytes[60, 8] = description ? [description.bytesize / 2, header.off_description].pack("V2") : "\0" * 8
          zero_pixel_format_reserved(bytes, header)
        end
        pad(bytes)
        bytes[4, 4] = [bytes.bytesize].pack("V")
        bytes
      end

      def header_with_explicit_description(header, bytes, explicit)
        pixel_format = header.pixel_format_bytes
        if !header.trailing.empty? &&
           !(pixel_format && header.off_pixel_format == bytes.bytesize - header.trailing.bytesize &&
             pixel_format == header.trailing)
          raise SerializeError, "cannot place an explicit EMF description with opaque header bytes"
        end

        fixed_size = bytes.bytesize - header.trailing.bytesize
        description = encode_explicit_description(explicit)
        bytes = bytes.byteslice(0, fixed_size)
        bytes[60, 8] = [description.bytesize / 2, fixed_size].pack("V2")
        pad(bytes << description)
        if fixed_size >= 100
          bytes[88, 8] = pixel_format ? [pixel_format.bytesize, bytes.bytesize].pack("V2") : "\0" * 8
          pixel_format.setbyte(27, 0) if pixel_format && pixel_format.bytesize >= 40
        end
        bytes << pixel_format if pixel_format
        bytes
      end

      def encode_explicit_description(explicit)
        text = explicit.encode(Encoding::UTF_8)
        raise SerializeError, "invalid encoding in explicit EMF description" unless text.valid_encoding?

        "#{text.sub(/\0+\z/, '')}\0".encode(Encoding::UTF_16LE).b
      rescue EncodingError
        raise SerializeError, "invalid encoding in explicit EMF description"
      end

      def zero_pixel_format_reserved(bytes, header)
        offset = header.off_pixel_format
        return unless offset && offset >= 100 && header.cb_pixel_format.to_i >= 40
        return unless offset + header.cb_pixel_format <= bytes.bytesize

        description_start = header.off_description
        description_end = description_start + (header.n_description * 2)
        return if header.n_description.positive? && description_start < offset + 40 && offset < description_end

        bytes.setbyte(offset + 27, 0)
      end

      def canonical_record(record)
        raise SerializeError, "cannot serialize #{record.class}" unless record.is_a?(Model::Emr::Records::WireAdapter)

        bytes = record.to_binary_s.dup
        return bytes if record.wire_class == Binary::Records::Raw
        return canonical_comment(bytes) if record.wire_class == Binary::Records::Comment

        type = record.type_id.to_i
        data_end = payload_end(bytes, type) || (bytes.bytesize - record.suffix.bytesize)
        alignment = -data_end % 4
        zero_field(bytes, data_end, alignment) if bytes.bytesize == data_end + alignment
        zero_ext_text_out_w_padding(bytes) if type == 84
        canonical_reserved_fields(bytes, type)
        pad(bytes)
        bytes[4, 4] = [bytes.bytesize].pack("V")
        bytes
      end

      def zero_ext_text_out_w_padding(bytes)
        return if bytes.bytesize < 60

        chars, string_offset, options = bytes.unpack("V3", offset: 44)
        fixed_size = options.anybits?(0x100) ? 60 : 76 # ETO_NO_RECT
        return if bytes.bytesize < fixed_size || chars.zero? || string_offset < fixed_size

        string_end = string_offset + (chars * 2)
        alignment = -string_end % 4
        dx_offset = bytes.unpack1("V", offset: fixed_size - 4)
        dx_length = chars * (options.anybits?(0x2000) ? 8 : 4) # ETO_PDY
        # Only the alignment gap immediately before a complete Dx array is
        # known padding; larger gaps and malformed layouts remain opaque.
        return unless dx_offset == string_end + alignment && dx_offset + dx_length <= bytes.bytesize

        zero_field(bytes, string_end, alignment)
      end

      def canonical_comment(bytes)
        length = bytes.unpack1("V", offset: 8)
        return bytes if length > bytes.bytesize - 12

        data = bytes.byteslice(12, length)
        if data.start_with?(EmfPlus::Serializer::IDENTIFIER)
          data = EmfPlus::Serializer.canonical_comment(data)
          return bytes unless data
        end
        pad([70, 12 + ((data.bytesize + 3) & ~3), data.bytesize].pack("V3") + data)
      end

      def payload_end(bytes, type)
        if type == 108 && bytes.bytesize >= 36 # SMALLTEXTOUT
          chars, flags = bytes.unpack("V2", offset: 16)
          return 36 + (flags.anybits?(0x100) ? 0 : 16) + (chars * (flags.anybits?(0x200) ? 1 : 2))
        end

        layout = PAYLOAD_LENGTHS[type]
        return unless layout && bytes.bytesize >= layout.first

        fixed, *length_offsets = layout
        fixed + length_offsets.sum { |offset| bytes.unpack1("V", offset: offset) }
      end

      def canonical_reserved_fields(bytes, type)
        color = COLORREF_OFFSETS[type]
        zero_field(bytes, color + 3, 1) if color

        case type
        when 82 # LOGFONT_PANOSE (possibly partial) inside EXTCREATEFONTINDIRECTW
          return unless bytes.bytesize.between?(105, 332)

          zero_field(bytes, 308, 4)
          zero_field(bytes, 330, 2)
        when 104 # PIXELFORMATDESCRIPTOR
          bytes.setbyte(35, 0) if bytes.bytesize >= 48
        when 111 # COLORCORRECTPALETTE
          zero_field(bytes, 20, 4) if bytes.bytesize >= 24
        when 119 # SETLINKEDUFIS
          zero_linked_ufi_reserved(bytes)
        end
      end

      def zero_linked_ufi_reserved(bytes)
        count = bytes.unpack1("V", offset: 8)
        return unless count

        offset = 12 + (count * 8)
        zero_field(bytes, offset, 8) if offset + 8 <= bytes.bytesize
      end

      def zero_field(bytes, offset, length)
        length = [length, bytes.bytesize - offset].min
        bytes[offset, length] = "\0" * length if length.positive?
      end

      def pad(bytes)
        bytes << ("\0" * (-bytes.bytesize % 4))
      end
    end
  end
end
