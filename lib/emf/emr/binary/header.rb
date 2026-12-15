# frozen_string_literal: true

require "bindata"

module Emf
  module Emr
    module Binary
      # EMR_HEADER fixed fields precede any description or pixel format data.
      # MS-EMF 2.3.4.2 uses the start of variable data to identify extensions.
      class Header < BinData::Record
        optional_parameter :fixed_header_size

        endian :little
        uint32 :i_type                # 1
        uint32 :n_size                # total record size in bytes
        rectl :rcl_bounds             # bounding rectangle in device units
        rectl :rcl_frame              # bounding rectangle in 0.01 mm units
        uint32 :d_signature           # 0x464D4520 (" EMF")
        uint32 :n_version             # 0x00010000 typical
        uint32 :n_bytes               # metafile size in bytes
        uint32 :n_records             # total record count
        uint16 :n_handles             # graphics object count + 1
        uint16 :s_reserved            # must be 0
        uint32 :n_description         # UTF-16LE char count of description (0 if none)
        uint32 :off_description       # byte offset to description from record start
        uint32 :n_pal_entries         # palette entries (used by EMR_EOF)
        size_l :szl_device            # reference device size in pixels
        size_l :szl_millimeters       # reference device size in 0.01 mm
        # Win95-and-later fields (absent in 88-byte headers).
        uint32 :cb_pixel_format, onlyif: -> { extension1? }       # PixelFormatDescriptor size, 0 if none
        uint32 :off_pixel_format, onlyif: -> { extension1? }      # offset to PixelFormatDescriptor
        uint32 :b_open_gl, onlyif: -> { extension1? }             # nonzero if OpenGL records present
        # Win98-and-later field (absent in 100-byte headers).
        size_l :szl_micrometers, onlyif: -> { fixed_size >= 108 } # device size in micrometers
        # Capture any trailing bytes beyond the declared optional fields.
        rest :trailing

        def self.fixed_size(size, chars, description, pixel_bytes = 0, pixel_offset = 0)
          return size if chars.zero? && [88, 100, 108].include?(size)

          first_data = description if buffer_fits?(size, 88, description, chars * 2)
          if (first_data.nil? || first_data >= 100) && buffer_fits?(size, 100, pixel_offset, pixel_bytes)
            first_data = [first_data, pixel_offset].compact.min
          end

          if first_data
            return 108 if first_data >= 108

            return first_data >= 100 ? 100 : 88
          end

          legacy_fixed_size(size)
        end

        # Layout used by constructed headers and by decoders without usable offsets.
        def self.legacy_fixed_size(size)
          return 108 if size > 100

          size > 88 ? 100 : 88
        end

        def self.buffer_fits?(size, minimum, offset, length)
          length.positive? && offset >= minimum && offset + length <= size
        end
        private_class_method :buffer_fits?

        def self.fixed_size_from_bytes(bytes, size)
          chars, description = bytes.unpack("V2", offset: 60) if bytes.bytesize >= 68 && size >= 88
          pixel_bytes, pixel_offset = bytes.unpack("V2", offset: 88) if bytes.bytesize >= 100 && size >= 100
          fixed_size(size, chars.to_i, description.to_i, pixel_bytes.to_i, pixel_offset.to_i)
        end

        def extension1?
          return eval_parameter(:fixed_header_size) >= 100 if has_parameter?(:fixed_header_size)

          self.class.fixed_size(n_size.to_i, n_description.to_i, off_description.to_i) >= 100
        end

        def fixed_size
          return eval_parameter(:fixed_header_size) if has_parameter?(:fixed_header_size)
          return 88 unless extension1?

          self.class.fixed_size(n_size.to_i, n_description.to_i, off_description.to_i, cb_pixel_format.to_i, off_pixel_format.to_i)
        end
      end
    end
  end
end
