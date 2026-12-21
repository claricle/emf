# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/bounded_fields"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        # MS-EMF 2.2.27 UniversalFontId (Checksum, Index), named as
        # ForceUfiMapping names them (BinData reserves `index`).
        class UniversalFontId < BinData::Record
          # Class-level accessors keep entries free of singleton methods, so a
          # record holding them survives Marshal.
          prepend Eikogram::Emf::Binary::ClassFieldAccessors

          endian :little
          uint32 :ufi_checksum
          uint32 :ufi_index
        end

        module Records
          # EMR_SETLINKEDUFIS (MS-EMF 2.3.11.18): uNumLinkedUFI, that many
          # UniversalFontId entries, then 8 reserved bytes. A body too short for
          # the entries or the reserved bytes keeps them absent, with the bytes
          # in `trailing`.
          class SetLinkedUfis < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::BoundedFields

            bounded :uint32, :u_num_linked_ufi, ends: 12, read_only: true
            bounded :array, :ufis, type: :universal_font_id, initial_length: :u_num_linked_ufi,
                                   ends: -> { 12 + (u_num_linked_ufi * 8) }, read_only: true
            bounded :string, :reserved, ends: -> { 20 + (u_num_linked_ufi * 8) }, length: 8
            rest :trailing

            [[:ufi_checksum, 0], [:ufi_index, 4]].each do |name, offset|
              define_method(name) do |index|
                to_binary_s.byteslice(ufi_position(index) + offset, 4).unpack1("V")
              end

              define_method("set_#{name}") do |index, value|
                position = ufi_position(index)
                raise ArgumentError, "UFI value must be an Integer" unless value.is_a?(Integer)
                raise RangeError, "UFI value must fit an unsigned 32-bit integer" unless (0..0xFFFFFFFF).cover?(value)

                replace_ufi_bytes(position + offset, 4, [value].pack("V"))
              end
            end

            # Entry `index`'s eight wire bytes.
            def ufi_bytes(index)
              to_binary_s.byteslice(ufi_position(index), 8).b
            end

            def set_ufi_bytes(index, value)
              replace_ufi_bytes(ufi_position(index), 8, value)
            end

            private

            # Record offset of entry `index`; the entries and the reserved bytes
            # after them must all lie inside the record.
            def ufi_position(index)
              raise ArgumentError, "truncated linked UFI array or reserved bytes" unless bounded_present?(:reserved)
              unless index.is_a?(Integer) && index >= 0 && index < u_num_linked_ufi
                raise ArgumentError, "UFI index must identify a declared entry"
              end

              12 + (index * 8)
            end

            def replace_ufi_bytes(offset, length, value)
              raise ArgumentError, "UFI value must be a String of #{length} bytes" unless value.is_a?(String) && value.bytesize == length

              bytes = to_binary_s.b
              bytes[offset, length] = value.b
              self.body = bytes.byteslice(8..)
            end
          end
        end
      end
    end
  end
end
