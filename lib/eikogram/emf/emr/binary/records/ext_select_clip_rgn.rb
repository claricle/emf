# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/variable_buffers"
require "eikogram/emf/emr/binary/record"
require "eikogram/emf/emr/binary/region_data"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMR_EXTSELECTCLIPRGN: emr + cbRgnData + dwMode + RgnData[cbRgnData].
          class ExtSelectClipRgn < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::VariableBuffers

            fixed_layout 16
            variable_buffer :region_bytes, offset: 16, length: :cb_rgn_data

            uint32 :cb_rgn_data
            uint32 :dw_mode
            region_data :rgn_data, byte_length: :cb_rgn_data, onlyif: -> { cb_rgn_data.positive? }
            rest :body
          end
        end
      end
    end
  end
end
