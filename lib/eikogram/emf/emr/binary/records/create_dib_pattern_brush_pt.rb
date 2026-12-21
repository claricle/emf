# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/variable_buffers"
require "eikogram/emf/emr/binary/dib_header"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMRCREATEDIBPATTERNBRUSHPT (MS-EMF 2.3.7.4).
          # Layout: emr, ihBrush, iUsage, offBmi, cbBmi, offBits, cbBits,
          #         then trailing BMI/bitmap data.
          class CreateDibPatternBrushPt < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::VariableBuffers

            fixed_layout 32
            variable_buffer :bmi_bytes, offset: :off_bmi, length: :cb_bmi
            variable_buffer :bits_bytes, offset: :off_bits, length: :cb_bits

            uint32 :ih_brush
            uint32 :i_usage
            uint32 :off_bmi
            uint32 :cb_bmi
            uint32 :off_bits
            uint32 :cb_bits
            rest :body

            # Read-only; computed from the current fields on each call.
            def dib_header_view
              DibHeader.view(off_bmi, cb_bmi, 32, body,
                             bits_offset: off_bits, bits_size: cb_bits)
            end
          end
        end
      end
    end
  end
end
