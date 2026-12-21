# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMR_PIE: emr + rclBox + ptlStart + ptlEnd (no rclBounds).
          class Pie < Eikogram::Emf::Emr::Binary::Record
            rectl :rcl_box
            point_l :ptl_start
            point_l :ptl_end
          end
        end
      end
    end
  end
end
