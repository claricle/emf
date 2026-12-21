# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/bounded_fields"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # MS-EMF EMR_CREATECOLORSPACEW: ihCS, a LogColorSpaceW (MS-EMF 2.2.12)
          # with a 520-byte UTF-16LE filename, dwFlags, cbData and cbData bytes of
          # embedded color profile. The LogColorSpaceW fields are present only
          # when the whole 588-byte structure is.
          class CreateColorspaceW < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::BoundedFields

            LCS_END = 12 + 588

            bounded :uint32, :ih_cs, ends: 12
            bounded :uint32, :lcs_signature, ends: LCS_END
            bounded :uint32, :lcs_version, ends: LCS_END
            bounded :uint32, :lcs_size, ends: LCS_END
            bounded :int32, :color_space_type, ends: LCS_END
            bounded :int32, :intent, ends: LCS_END
            # CIEXYZTRIPLE: red, green and blue CIEXYZ, each x, y, z FXPT2DOT30.
            bounded :array, :endpoints, ends: LCS_END, type: :int32le, initial_length: 9
            bounded :uint32, :gamma_red, ends: LCS_END
            bounded :uint32, :gamma_green, ends: LCS_END
            bounded :uint32, :gamma_blue, ends: LCS_END
            bounded :string, :filename_bytes, ends: LCS_END, length: 520
            bounded :uint32, :dw_flags, ends: LCS_END + 8
            bounded :uint32, :cb_data, ends: LCS_END + 8, read_only: true
            bounded :string, :profile_bytes, ends: -> { LCS_END + 8 + cb_data }, read_length: :cb_data
            rest :trailing

            def endpoints_bytes
              endpoints.pack("l<9")
            end

            def endpoints_bytes=(value)
              raise ArgumentError, "endpoints_bytes must be a String of 36 bytes" unless value.is_a?(String) && value.bytesize == 36

              self.endpoints = value.unpack("l<9")
            end

            def filename
              utf16_text(filename_bytes)
            end
          end
        end
      end
    end
  end
end
