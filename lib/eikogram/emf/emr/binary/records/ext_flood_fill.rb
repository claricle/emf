# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"
require "eikogram/emf/emr/binary/state_record_body"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class ExtFloodFill < Eikogram::Emf::Emr::Binary::Record
            include StateRecordBody

            BODY_SIZE = 16

            point_l :start
            color_ref :color
            uint32 :flood_fill_mode
            rest :trailing
          end
        end
      end
    end
  end
end
