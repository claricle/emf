# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/bounded_fields"
require "eikogram/emf/emr/binary/variable_buffers"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # MS-EMF EMR_SETICMPROFILEW: dwFlags, cbName, cbData, then cbName bytes
          # of UTF-16LE profile name and cbData bytes of profile data.
          class SetIcmProfileW < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::VariableBuffers
            include Eikogram::Emf::Emr::Binary::BoundedFields

            fixed_layout 20
            variable_buffer :icm_name_bytes, offset: 20, length: -> { u32_at(12) }
            variable_buffer :icm_profile_bytes, offset: -> { 20 + u32_at(12) }, length: -> { u32_at(16) }

            bounded :uint32, :dw_flags, ends: 20
            bounded :uint32, :cb_name, ends: 20, read_only: true
            bounded :uint32, :cb_data, ends: 20, read_only: true
            bounded :string, :name_bytes, ends: -> { 20 + cb_name }, read_length: :cb_name
            bounded :string, :profile_bytes, ends: -> { 20 + cb_name + cb_data }, read_length: :cb_data
            rest :trailing

            def profile_name
              utf16_text(name_bytes)
            end
          end
        end
      end
    end
  end
end
