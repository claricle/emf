# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class ScaleViewportExtEx < Eikogram::Emf::Emr::Binary::Record
            int32 :x_num
            int32 :x_denom
            int32 :y_num
            int32 :y_denom
          end
        end
      end
    end
  end
end
