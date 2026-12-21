# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class SetBrushOrgEx < Eikogram::Emf::Emr::Binary::Record
            point_l :ptl_origin
          end
        end
      end
    end
  end
end
