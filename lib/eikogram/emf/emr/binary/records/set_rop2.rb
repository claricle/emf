# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class SetRop2 < Eikogram::Emf::Emr::Binary::Record
            uint32 :rop2
          end
        end
      end
    end
  end
end
