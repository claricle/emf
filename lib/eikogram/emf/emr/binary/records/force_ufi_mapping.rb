# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/bounded_fields"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMR_FORCEUFIMAPPING (MS-EMF 2.3.11.2): one UniversalFontId (2.2.27),
          # a Checksum and an Index. A body shorter than the identifier keeps both
          # fields absent and its bytes in `trailing`.
          class ForceUfiMapping < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::BoundedFields

            bounded :uint32, :ufi_checksum, ends: 16
            bounded :uint32, :ufi_index, ends: 16
            rest :trailing

            # The UniversalFontId's eight wire bytes.
            def ufi_bytes
              ufi_checksum
              to_binary_s.byteslice(8, 8).b
            end

            def ufi_bytes=(value)
              ufi_checksum
              raise ArgumentError, "UFI value must be a String of 8 bytes" unless value.is_a?(String) && value.bytesize == 8

              self.ufi_checksum, self.ufi_index = value.unpack("V2")
            end
          end
        end
      end
    end
  end
end
