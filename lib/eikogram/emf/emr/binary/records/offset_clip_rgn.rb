# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class OffsetClipRgn < Eikogram::Emf::Emr::Binary::Record
            point_l :ptl_offset
          end
        end
      end
    end
  end
end
