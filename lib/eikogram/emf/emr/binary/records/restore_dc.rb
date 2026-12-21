# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMR_RESTOREDC: iType, nSize, int32 SavedDC (relative or absolute index).
          class RestoreDc < Eikogram::Emf::Emr::Binary::Record
            int32 :saved_dc
          end
        end
      end
    end
  end
end
