# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/with_bounds"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class PolyBezierTo < Eikogram::Emf::Emr::Binary::WithBounds
            uint32 :cptl
            array :aptl, type: :point_l, initial_length: :cptl
          end
        end
      end
    end
  end
end
