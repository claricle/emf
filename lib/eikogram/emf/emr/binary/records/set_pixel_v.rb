# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMR_SETPIXELV: emr + ptlPixel (POINTL) + crColor (COLORREF).
          class SetPixelV < Eikogram::Emf::Emr::Binary::Record
            point_l :ptl_pixel
            color_ref :cr_color
          end
        end
      end
    end
  end
end
