# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class SetArcDirection < Eikogram::Emf::Emr::Binary::Record
            uint32 :arc_direction
          end
        end
      end
    end
  end
end
