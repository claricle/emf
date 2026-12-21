# frozen_string_literal: true

require "bindata"
require "eikogram/emf/emr/binary/record"

module Eikogram
  module Emf
    module Emr
      module Binary
        module Records
          # EMR_SETMETARGN: no payload, just the header.
          class SetMetArgn < Eikogram::Emf::Emr::Binary::Record
          end
        end
      end
    end
  end
end
