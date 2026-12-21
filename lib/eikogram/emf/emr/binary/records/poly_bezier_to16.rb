# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/with_bounds"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class PolyBezierTo16 < Eikogram::Emf::Emr::Binary::WithBounds
            uint32 :cpts
            array :apts, type: :point_s, initial_length: :cpts
          end
        end
      end
    end
  end
end
