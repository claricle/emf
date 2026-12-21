# frozen_string_literal: true

require "bindata"
require "emf/emr/binary/bounded_fields"
require "emf/emr/binary/record"

module Emf
  module Emr
    module Binary
      module Records
        # MS-EMF EMR_COLORMATCHTOTARGETW: dwAction, dwFlags, cbName, cbData,
        # then cbName bytes of UTF-16LE target profile name and cbData bytes of
        # profile data.
        class ColorMatchToTargetW < Emf::Emr::Binary::Record
          include Emf::Emr::Binary::BoundedFields

          bounded :uint32, :dw_action, ends: 24
          bounded :uint32, :dw_flags, ends: 24
          bounded :uint32, :cb_name, ends: 24, read_only: true
          bounded :uint32, :cb_data, ends: 24, read_only: true
          bounded :string, :name_bytes, ends: -> { 24 + cb_name }, read_length: :cb_name
          bounded :string, :profile_bytes, ends: -> { 24 + cb_name + cb_data }, read_length: :cb_data
          rest :trailing

          def profile_name
            utf16_text(name_bytes)
          end
        end
      end
    end
  end
end
