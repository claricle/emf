# frozen_string_literal: true

require "bindata"
require "eikogram/emf/text/utf16"
require "eikogram/emf/emr/binary/record"
require "eikogram/emf/emr/binary/poly_text_out_fields"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMR_POLYTEXTOUTW (MS-EMF 2.3.5.33): EmrText descriptors over UTF-16LE
          # strings, decoded through Eikogram::Emf::Text::Utf16 like EMR_EXTTEXTOUTW.
          class PolyTextOutW < Eikogram::Emf::Emr::Binary::Record
            include Eikogram::Emf::Emr::Binary::PolyTextOutFields

            # Unpaired surrogates, embedded NULs and odd lengths in entry
            # `index`; byte offsets are within that entry's string.
            def text_diagnostics(index)
              Eikogram::Emf::Text::Utf16.decode(text_bytes(index)).diagnostics
            end

            private

            def char_size = 2

            def decode_text(bytes)
              Eikogram::Emf::Text::Utf16.decode(bytes).string
            end
          end
        end
      end
    end
  end
end
