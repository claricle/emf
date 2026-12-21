# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"
require "eikogram/emf/emr/binary/poly_text_out_fields"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMR_POLYTEXTOUTA (MS-EMF 2.3.5.32): EmrText descriptors over 8-bit
          # strings, read as Windows-1252 like EMR_EXTTEXTOUTA.
          class PolyTextOutA < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::PolyTextOutFields

            # ANSI strings carry no UTF-16 problems to report.
            def text_diagnostics(index)
              text_bytes(index)
              []
            end

            private

            def char_size = 1

            def decode_text(bytes)
              bytes.dup.force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
            end
          end
        end
      end
    end
  end
end
