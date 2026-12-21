# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          class SetStretchBltMode < Eikogram::Emf::Emr::Binary::Record
            uint32 :stretch_mode
          end
        end
      end
    end
  end
end
