# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMR_RECTANGLE: emr + rclBox per MS-EMF 2.3.5.
          # No rclBounds.
          class Rectangle < Eikogram::Emf::Emr::Binary::Record
            rectl :rcl_box
          end
        end
      end
    end
  end
end
