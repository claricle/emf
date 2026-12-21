# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emf_plus/records/primitives/relative_coordinate"

module Eikogram
  module Emf
    module EmfPlus
      module Records
        module Primitives
          # EmfPlusPointR (2.2.2.37): relative location, each axis 7 or 15 bits.
          class PointR < Body
            endian :little
            relative_coordinate :x
            relative_coordinate :y
          end
        end
      end
    end
  end
end
