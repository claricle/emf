# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class SetPolyFillMode < Eikogram::Emf::Emr::Binary::Record
            uint32 :poly_fill_mode
          end
        end
      end
    end
  end
end
