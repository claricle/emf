# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"
require "eikogram/emf/emr/binary/font"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class CreateFontIndirectW < Eikogram::Emf::Emr::Binary::Record
            uint32 :ih_object
            font_body :body, byte_length: -> { n_size - 12 }

            def elw
              body.font
            end
          end
        end
      end
    end
  end
end
