# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class IntersectClipRect < Eikogram::Emf::Emr::Binary::Record
            rectl :rcl_clip
          end
        end
      end
    end
  end
end
