# frozen_string_literal: true

require "bindata"
require "emf/text/utf16"
require "emf/emr/binary/record"
require "emf/emr/binary/poly_text_out_fields"

module Emf
  module Emr
    module Binary
      module Records
        # EMR_POLYTEXTOUTW (MS-EMF 2.3.5.33): EmrText descriptors over UTF-16LE
        # strings, decoded through Emf::Text::Utf16 like EMR_EXTTEXTOUTW.
        class PolyTextOutW < Emf::Emr::Binary::Record
          include Emf::Emr::Binary::PolyTextOutFields

          # Unpaired surrogates, embedded NULs and odd lengths in entry
          # `index`; byte offsets are within that entry's string.
          def text_diagnostics(index)
            Emf::Text::Utf16.decode(text_bytes(index)).diagnostics
          end

          private

          def char_size = 2

          def decode_text(bytes)
            Emf::Text::Utf16.decode(bytes).string
          end
        end
      end
    end
  end
end
