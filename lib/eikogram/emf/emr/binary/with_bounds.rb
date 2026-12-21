# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        # Many drawing records start with an RECTL bounding box after the header.
        class WithBounds < Eikogram::Emf::Emr::Binary::Record
          rectl :rcl_bounds
        end
      end
    end
  end
end
