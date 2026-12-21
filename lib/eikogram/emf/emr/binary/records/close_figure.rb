# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # Control record with no payload (just iType and nSize).
          class CloseFigure < Eikogram::Emf::Emr::Binary::Record
          end
        end
      end
    end
  end
end
