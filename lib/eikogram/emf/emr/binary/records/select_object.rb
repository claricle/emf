# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class SelectObject < Eikogram::Emf::Emr::Binary::Record
            uint32 :ih_object
          end
        end
      end
    end
  end
end
