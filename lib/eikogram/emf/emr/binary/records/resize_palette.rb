# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"
require "eikogram/emf/emr/binary/palette_body"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class ResizePalette < Eikogram::Emf::Emr::Binary::Record
            uint32 :ih_pal
            uint32 :entry_count
            rest :trailing

            def body
              PaletteBody.new(self, to_binary_s.byteslice(8..))
            end

            def body=(value)
              bytes = value.to_s
              raise ArgumentError, "invalid palette body length" if bytes.bytesize < 8

              replacement = self.class.read(to_binary_s.byteslice(0, 8) + bytes)
              assign(replacement.snapshot)
            end
          end
        end
      end
    end
  end
end
